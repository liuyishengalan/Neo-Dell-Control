#include "warrantyform.h"
#include <QApplication>
#include <QHBoxLayout>
#include <QJsonArray>
#include <QJsonDocument>
#include <QLabel>
#include <QPushButton>
#include <QTimer>
#include <QVBoxLayout>
#include <QWebEngineDownloadRequest>
#include <QWebEngineLoadingInfo>
#include <QWebEngineNewWindowRequest>
#include <QWebEngineProfile>
#include <QWebEngineScript>
#include <QWebEngineSettings>
#include <QWebEngineView>
#include <QtWebEngineCore/qtwebenginecoreversion.h>
#include <cstdio>
#include <sys/stat.h>

class DellPage final : public QWebEnginePage {
public:
  using QWebEnginePage::QWebEnginePage;
  static bool allowed(const QUrl &url) {
    return url.scheme() == "https" && url.port(443) == 443 &&
           url.userInfo().isEmpty() &&
           QStringList{"www.dell.com", "www.dell.com.cn", "dell.com"}.contains(
               url.host());
  }

protected:
  bool acceptNavigationRequest(const QUrl &url, NavigationType,
                               bool main) override {
    return main ? allowed(url) : WarrantyForm::allowedFrame(url);
  }
  QStringList chooseFiles(FileSelectionMode, const QStringList &,
                          const QStringList &) override {
    return {};
  }
};

static void writeResult(const QVariantMap &data) {
  auto line = QJsonDocument::fromVariant(data).toJson(QJsonDocument::Compact);
  std::fwrite(line.constData(), 1, line.size(), stdout);
}
static void finish(const QVariantMap &data) {
  writeResult(data);
  QApplication::quit();
}
int main(int argc, char **argv) {
  // Keep the helper's WebEngine storage private to this desktop user.
  umask(0077);
  QApplication app(argc, argv);
  app.setDesktopFileName("dell-control");
  app.setWindowIcon(QIcon(":/control.ico"));
  char input[4096] = {};
  if (!std::fgets(input, sizeof input, stdin))
    return 2;
  const auto request = QJsonDocument::fromJson(input).toVariant().toMap();
  const auto tag = request.value("tag").toString();
  const auto model = request.value("model").toString().trimmed();
  auto locale = request.value("locale").toString();
  if (!Support::validTag(tag) || model.isEmpty())
    return 2;
  auto words = catalog("en");
  if (QStringList{"es", "fr", "zh-Hans", "zh-Hant"}.contains(locale))
    words.insert(catalog(locale));
  else
    locale = "en";
  auto label = [&](const QString &key) { return words.value(key).toString(); };
  // This named profile belongs to Dell Control, independent of desktop browsers.
  QWebEngineProfile profile(QStringLiteral("DellSupport"));
  profile.setHttpCacheType(QWebEngineProfile::MemoryHttpCache);
  profile.setHttpAcceptLanguage(locale);
#if QTWEBENGINECORE_VERSION >= QT_VERSION_CHECK(6, 11, 0)
  profile.setPersistentCookiesPolicy(QWebEngineProfile::OnlyPersistentCookies);
#endif
  QObject::connect(&profile, &QWebEngineProfile::downloadRequested, &profile,
                   [](QWebEngineDownloadRequest *r) { r->cancel(); });
  int tick = 0, attempt = 0, verifiedAt = 0, searches = 0;
  int httpStatus = 0;
  enum class Action { Lookup, ReadPage };
  bool waitingForSearch = false, verifying = false, loaded = false;
  bool opened = false, complete = false, reading = false;
  QTimer poll;
  QVariantMap product;
  QString error;
  QWidget window;
  auto layout = new QVBoxLayout(&window);
  auto bar = new QHBoxLayout;
  auto status = new QLabel;
  status->setWordWrap(true);
  status->setTextFormat(Qt::PlainText);
  auto retry = new QPushButton(label("Retry"));
  auto check = new QPushButton(label("CheckSupportPage"));
  auto browser = new QPushButton(label("ImportBrowser"));
  auto save = new QPushButton(label("SaveDeviceOnly"));
  auto close = new QPushButton(label("Close"));
  bar->addWidget(status, 1);
  bar->addWidget(retry);
  bar->addWidget(check);
  bar->addWidget(browser);
  bar->addWidget(save);
  bar->addWidget(close);
  layout->addLayout(bar);

  // Leave failures visible. Only verified results or explicit user actions
  // close this window.
  auto fail = [&](QString reason) {
    if (complete || !error.isEmpty())
      return;
    poll.stop();
    error = reason;
    QString message = label(Support::failureLabel(reason));
    if (httpStatus >= 400 || reason == "denied") {
      const auto stage = label("DellSupport");
      const auto code = httpStatus ? QString(" · HTTP %1").arg(httpStatus) : QString();
      message.prepend(stage + code + " · ");
    }
    status->setText(message);
    retry->setEnabled(true);
    check->setVisible(reason == "timeout" || reason == "coverage");
    save->setVisible(reason == "coverage" && !product.isEmpty());
  };
  DellPage page(&profile);
  QWebEngineView view;
  layout->addWidget(&view, 1);
  view.setContextMenuPolicy(Qt::NoContextMenu);
  view.setPage(&page);
  QObject::connect(&page, &QWebEnginePage::newWindowRequested, &page,
                   [&](QWebEngineNewWindowRequest &request) {
    const auto url = request.requestedUrl();
    if (request.isUserInitiated() && DellPage::allowed(url) &&
        url.path().startsWith("/support/"))
      request.openIn(&page);
  });
  page.settings()->setAttribute(QWebEngineSettings::JavascriptCanOpenWindows,
                                false);
  page.settings()->setAttribute(
      QWebEngineSettings::JavascriptCanAccessClipboard, false);
  page.settings()->setAttribute(QWebEngineSettings::ScreenCaptureEnabled,
                                false);
  page.setAudioMuted(true);
  auto start = [&](Action action) {
    const bool reload = action != Action::ReadPage;
    waitingForSearch = verifying = false;
    ++attempt;
    tick = verifiedAt = searches = httpStatus = 0;
    loaded = !reload && !page.isLoading();
    opened = reading = false;
    error.clear();
    product.clear();
    retry->setEnabled(false);
    check->hide();
    save->hide();
    status->setText(label(reload ? "ConnectingSupport" : "Syncing"));
    if (reload)
      page.setUrl(WarrantyForm::home);
    if (error.isEmpty())
      poll.start(1000);
  };
  auto accept = [&](const QVariantMap &result) {
    complete = true;
    poll.stop();
    status->setText(label("Syncing"));
    retry->setEnabled(false);
    browser->setEnabled(false);
    save->setEnabled(false);
    finish(result);
  };
  QObject::connect(retry, &QPushButton::clicked, &page, [&] { start(Action::Lookup); });
  QObject::connect(check, &QPushButton::clicked, &page, [&] { start(Action::ReadPage); });
  QObject::connect(browser, &QPushButton::clicked, &page, [&] {
    complete = true;
    finish({{"error", "browser"}});
  });
  QObject::connect(save, &QPushButton::clicked, &page,
                   [&] { accept(product); });
  QObject::connect(close, &QPushButton::clicked, &window, &QWidget::close);
  QObject::connect(&page, &QWebEnginePage::renderProcessTerminated, &page,
                   [&] { fail("renderer"); });
  window.resize(1060, 780);
  window.setWindowTitle("Dell Control · Dell Support");
  window.show();
  QObject::connect(
      &page, &QWebEnginePage::loadingChanged, &page,
      [&](const QWebEngineLoadingInfo &info) {
        using Load = QWebEngineLoadingInfo;
        if (complete || !error.isEmpty())
          return;
        if (info.status() == Load::LoadStartedStatus) {
          loaded = waitingForSearch = verifying = false;
          tick = verifiedAt = searches = httpStatus = 0;
          opened = false;
          product.clear();
          retry->setEnabled(false);
          status->setText(label("Syncing"));
          return;
        }
        if (!DellPage::allowed(info.url()) || info.status() == Load::LoadStoppedStatus)
          return;
        if (info.errorDomain() == Load::HttpStatusCodeDomain)
          httpStatus = info.errorCode();
        if (httpStatus >= 400)
          fail(Support::httpFailure(httpStatus));
        else if (info.status() == Load::LoadFailedStatus)
          fail("network");
        else
          loaded = info.status() == Load::LoadSucceededStatus;
      });
  auto waitForUser = [&] {
    if (verifying)
      return;
    verifying = true;
    waitingForSearch = false;
    product.clear();
    verifiedAt = 0;
    retry->setEnabled(false);
    status->setText(label("SupportVerification"));
  };
  const auto snapshot = WarrantyForm::guarded(QStringLiteral(R"JS((()=>{
            if(!['www.dell.com','www.dell.com.cn','dell.com'].includes(location.hostname))return null;
            const search = %1;
            const failure = String(document.dellControlSearch?.failure || "");
            const body=(document.body?.innerText||'').slice(0,80000);
            if (search === "ready" || search === "missing") return [search,failure,body,""];
            const title=[...document.querySelectorAll('h1,h2,[role=heading],[class*=product-name]')]
                .filter(h=>h.getClientRects().length).map(h=>h.innerText).filter(Boolean).slice(0,20).join('\n');
            const images=[...document.images].filter(i=>i.closest('main,[class*=product],[id*=product]'))
                .flatMap(i=>[i.currentSrc,i.src,i.dataset.src]).filter(Boolean).slice(0,60);
            return [search,failure,body,title,...images];
        })())JS").arg(WarrantyForm::searchState(tag)));
  QObject::connect(&poll, &QTimer::timeout, &page, [&] {
    if (complete || !error.isEmpty())
      return;
    if (!verifying && !waitingForSearch && ++tick > 45) {
      fail(product.isEmpty() ? "timeout" : "coverage");
      return;
    }
    if (reading || !loaded || !DellPage::allowed(page.url()))
      return;
    reading = true;
    page.runJavaScript(snapshot, QWebEngineScript::ApplicationWorld,
        [&, generation = attempt](const QVariant &value) {
          if (complete || generation != attempt || !error.isEmpty())
            return;
          reading = false;
          if (!value.isValid() || !loaded || !DellPage::allowed(page.url()))
            return;
          if (value.toString() == "verification") {
            waitForUser();
            return;
          }
          if (verifying) {
            verifying = false;
            tick = 0;
            status->setText(label("SupportAfterVerification"));
          }
          auto document = value.toStringList();
          if (document.size() < 4)
            return;
          const auto search = document.takeFirst();
          const auto requestStatus = document.takeFirst().toInt();
          if (Support::denied(document.value(0))) {
            fail("denied");
            return;
          }
          // A slow user or an open verification dialog must not consume
          // the time allotted to reading the result.
          waitingForSearch = search == "ready";
          if (waitingForSearch) {
            status->setText(label("SupportHomeSearch"));
            return;
          }
          if (search == "missing") {
            if (tick >= 8)
              status->setText(label("SupportManualSearch"));
            return;
          }
          if (search.toInt() > searches) {
            searches = search.toInt();
            tick = 0;
            retry->setEnabled(false);
            status->setText(label("Syncing"));
          }
          auto data = Support::parse(tag, document, model);
          if (data.isEmpty()) {
            product.clear();
            verifiedAt = 0;
            if (searches && tick >= 8) {
              auto message = label("SupportStalled");
              if (requestStatus >= 400 && requestStatus <= 599)
                message.prepend(label("DellSupport") +
                                QString(" · HTTP %1 · ").arg(requestStatus));
              status->setText(message);
              retry->setEnabled(true);
            }
            return;
          }
          product = data;
          retry->setEnabled(false);
          status->setText(data.value("name").toString() + label("CheckingWarranty"));
          if (data.contains("until")) {
            // Keep the page open briefly for lazy-loaded product artwork.
            if (!verifiedAt)
              verifiedAt = tick;
            if (data.contains("image") || tick - verifiedAt >= 2 || tick >= 45)
              accept(data);
            return;
          }
          verifiedAt = 0;
          if (!opened) {
            auto rule =
                QJsonDocument(
                    QJsonArray{Support::patterns()["DetailsButton"].toString()})
                    .toJson(QJsonDocument::Compact);
            page.runJavaScript(WarrantyForm::guarded(QString(R"JS((()=>{
                    const pattern=new RegExp(%1[0],"i");
                    const el=[...document.querySelectorAll("button,a,[role=button]")].find(e=>e.getClientRects().length&&pattern.test((e.innerText||"").trim()));
                    if(!el)return false;
                    const href=el.getAttribute("href");
                    if(href&&!href.startsWith("#"))return false;
                    el.click();return true;
                })())JS")
                                   .arg(QString::fromUtf8(rule))),
                               QWebEngineScript::ApplicationWorld,
                               [&, generation](QVariant clicked) {
                                 if (complete || generation != attempt || !error.isEmpty())
                                   return;
                                 if (clicked.toString() == "verification")
                                   waitForUser();
                                 else if (clicked.toBool())
                                   opened = true;
                               });
          }
        });
  });
  start(Action::Lookup);
  const int exitCode = app.exec();
  if (!complete && !error.isEmpty()) {
    writeResult({{"error", error}});
  }
  complete = true;
  return exitCode;
}
