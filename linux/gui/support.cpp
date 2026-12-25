#include "supportdata.h"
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
#include <QWebEngineProfile>
#include <QWebEngineSettings>
#include <QWebEngineView>
#include <cstdio>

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
    return main ? allowed(url) : url.scheme() == "https";
  }
  QWebEnginePage *createWindow(WebWindowType) override { return nullptr; }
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
  QApplication app(argc, argv);
  app.setDesktopFileName("dell-control");
  app.setWindowIcon(QIcon(":/control.ico"));
  char input[16] = {};
  if (!std::fgets(input, sizeof input, stdin))
    return 2;
  QString tag = QString::fromLatin1(input).trimmed();
  if (!Support::validTag(tag))
    return 2;
  QWebEngineProfile profile;
  QObject::connect(&profile, &QWebEngineProfile::downloadRequested, &profile,
                   [](QWebEngineDownloadRequest *r) { r->cancel(); });
  const QUrl overview(
      "https://www.dell.com/support/home/en-us/product-support/servicetag/" +
      tag + "/overview");
  int tick = 0, attempt = 0;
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
  auto retry = new QPushButton("Retry");
  auto browser = new QPushButton("Open browser and import");
  auto save = new QPushButton("Save device only");
  auto close = new QPushButton("Close");
  bar->addWidget(status, 1);
  bar->addWidget(retry);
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
    if (reason == "denied")
      status->setText("Dell denied this request. Try the page in your browser "
                      "or enter coverage manually.");
    else if (reason == "network")
      status->setText("Dell Support could not load. Check your connection or "
                      "try your browser.");
    else if (reason == "renderer")
      status->setText(
          "The web renderer stopped unexpectedly. Retry or open your browser.");
    else if (!product.isEmpty())
      status->setText("Device verified. No unambiguous warranty end date "
                      "found. Existing coverage kept.");
    else
      status->setText(
          "Device verification timed out. Check the page or try your browser.");
    retry->setEnabled(true);
    save->setVisible(!product.isEmpty());
  };
  DellPage page(&profile);
  QWebEngineView view;
  layout->addWidget(&view, 1);
  view.setContextMenuPolicy(Qt::NoContextMenu);
  view.setPage(&page);
  page.settings()->setAttribute(QWebEngineSettings::JavascriptCanOpenWindows,
                                false);
  page.settings()->setAttribute(
      QWebEngineSettings::JavascriptCanAccessClipboard, false);
  page.settings()->setAttribute(QWebEngineSettings::ScreenCaptureEnabled,
                                false);
  page.setAudioMuted(true);
  auto start = [&] {
    ++attempt;
    tick = 0;
    opened = reading = false;
    error.clear();
    product.clear();
    retry->setEnabled(false);
    save->hide();
    status->setText("Connecting to Dell Support…");
    page.setUrl(overview);
    if (error.isEmpty())
      poll.start(1000);
  };
  auto accept = [&](const QVariantMap &result) {
    complete = true;
    poll.stop();
    status->setText("Saving device information…");
    retry->setEnabled(false);
    browser->setEnabled(false);
    save->setEnabled(false);
    finish(result);
  };
  QObject::connect(retry, &QPushButton::clicked, &page, start);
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
        if (!DellPage::allowed(info.url()))
          return;
        if (info.errorDomain() == QWebEngineLoadingInfo::HttpStatusCodeDomain &&
            (info.errorCode() == 401 || info.errorCode() == 403 ||
             info.errorCode() == 429))
          fail("denied");
        else if (info.status() == QWebEngineLoadingInfo::LoadFailedStatus)
          fail("network");
      });
  QObject::connect(&poll, &QTimer::timeout, &page, [&] {
    if (complete || !error.isEmpty())
      return;
    if (++tick > 26) {
      fail(product.isEmpty() ? "timeout" : "coverage");
      return;
    }
    if (reading || !DellPage::allowed(page.url()))
      return;
    reading = true;
    page.runJavaScript(
        R"JS((()=>{
            if(!['www.dell.com','www.dell.com.cn','dell.com'].includes(location.hostname))return null;
            const body=(document.body?.innerText||'').slice(0,80000);
            const title=[...document.querySelectorAll('h1,h2,[class*=product-name]')].map(h=>h.innerText).filter(Boolean).slice(0,12).join('\n');
            const images=[...document.images].filter(i=>i.naturalWidth>=90&&i.closest('main,[class*=product],[id*=product]')).map(i=>i.currentSrc).slice(0,30);
            return [body,title,...images];
        })())JS",
        [&, generation = attempt](const QVariant &value) {
          if (complete || generation != attempt || !error.isEmpty())
            return;
          reading = false;
          if (!value.isValid() || !DellPage::allowed(page.url()))
            return;
          auto document = value.toStringList();
          if (Support::denied(document.value(0))) {
            fail("denied");
            return;
          }
          auto data = Support::parse(tag, document);
          if (data.isEmpty())
            return;
          if (data.contains("until")) {
            accept(data);
            return;
          }
          product = data;
          status->setText("Service Tag verified. Checking coverage… You can "
                          "also expand the warranty details on this page.");
          if (!opened) {
            auto rule =
                QJsonDocument(
                    QJsonArray{Support::patterns()["DetailsButton"].toString()})
                    .toJson(QJsonDocument::Compact);
            page.runJavaScript(QString(R"JS((()=>{
                    const pattern=new RegExp(%1[0],"i");
                    const el=[...document.querySelectorAll("button,a,[role=button]")].find(e=>e.getClientRects().length&&pattern.test((e.innerText||"").trim()));
                    if(!el)return false;
                    const href=el.getAttribute("href");
                    if(href&&!href.startsWith("#"))return false;
                    el.click();return true;
                })())JS")
                                   .arg(QString::fromUtf8(rule)),
                               [&, generation](QVariant clicked) {
                                 if (!complete && generation == attempt &&
                                     clicked.toBool())
                                   opened = true;
                               });
          }
        });
  });
  start();
  const int exitCode = app.exec();
  if (!complete && !error.isEmpty()) {
    writeResult({{"error", error}});
  }
  complete = true;
  return exitCode;
}
