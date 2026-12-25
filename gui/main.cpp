#include "catalog.h"
#include "productphoto.h"
#include "transport.h"
#include "windowsupport.h"
#include <QApplication>
#include <QClipboard>
#include <QDir>
#include <QFile>
#include <QFileDialog>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocale>
#include <QMenu>
#include <QPointer>
#include <QProcess>
#include <QQmlApplicationEngine>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QSaveFile>
#include <QSettings>
#include <QStandardPaths>
#include <QStyle>
#include <QSysInfo>
#include <QSystemTrayIcon>
#include <QTimer>

#ifdef Q_OS_WIN
#include "../windows/traymenu.h"
#else
using TrayMenu = QMenu;
#endif

class Backend final : public QObject {
  Q_OBJECT
  Q_CLASSINFO("D-Bus Interface", "org.dellcontrol.Window")
  Q_PROPERTY(QVariantMap strings MEMBER strings NOTIFY languageChanged)
  Q_PROPERTY(QStringList languageNames MEMBER languageNames CONSTANT)
  Q_PROPERTY(
      int language READ language WRITE setLanguage NOTIFY languageChanged)
  Q_PROPERTY(bool animations READ animations CONSTANT)
  Q_PROPERTY(QVariantMap trace MEMBER trace NOTIFY traceChanged)
  QVariantMap trace;
  bool copyAfterTrace = false;
  const QStringList codes = {"system", "en", "fr", "es", "zh-Hans", "zh-Hant"};
  QStringList languageNames = {"System"};
  int selectedLanguage = -1;
  QVariantMap strings;
  QPointer<QQuickWindow> window;

  Q_PROPERTY(QVariantMap data READ data NOTIFY sampled)
  Q_PROPERTY(QVariantMap session READ session NOTIFY updated)
  Q_PROPERTY(QVariantMap tables READ tables NOTIFY discovered)
  Q_PROPERTY(QString error READ error NOTIFY updated)
  Q_PROPERTY(QString serviceTag READ serviceTag NOTIFY updated)
  Q_PROPERTY(QVariantMap device MEMBER device NOTIFY deviceChanged)
  Q_PROPERTY(bool webView2 READ webView2 CONSTANT)
  Q_PROPERTY(bool syncing MEMBER syncing NOTIFY updated)
  Q_PROPERTY(QString supportStatus MEMBER supportStatus NOTIFY updated)
  QString tag, supportStatus;
  QVariantMap device;
  QProcess support;
  bool syncing = false, awaitTag = false;
  QString syncMode, localeCode;
  QVariantMap pendingCoverage;
  QString deviceId;
  QString localId() const {
    return "devices/" +
           Support::key(QString::fromLatin1(QSysInfo::machineUniqueId()) +
                        readings.value("model").toString());
  }
  QString record() const { return "records/" + deviceId; }
  void loadDevice() {
    QSettings settings;
    deviceId =
        tag.isEmpty()
            ? settings.value(localId(), localId().section('/', 1)).toString()
            : Support::key(tag);
    device = settings.value(record()).toMap();
    emit deviceChanged();
  }
  void storeDevice() {
    QSettings settings;
    settings.setValue(localId(), deviceId);
    settings.setValue(record(), device);
    settings.sync();
    if (settings.status() != QSettings::NoError)
      supportStatus += strings["LocalSaveFailed"].toString();
    emit deviceChanged();
    emit updated();
  }
  void missingSupport() {
    syncing = false;
    supportStatus = strings[webView2() ? "MissingSupportComponent"
                                       : "MissingWebEngine"].toString();
    emit updated();
    if (!webView2())
      emit browserImportRequested(false);
  }
  void finishSync() {
    syncing = false;
    const auto output = support.readAllStandardOutput();
    if (webView2()) {
      const auto data = Support::windowsResult(
          output, tag, readings.value("model").toString());
      if (support.exitStatus() != QProcess::NormalExit ||
          support.exitCode() != 0 || data.isEmpty()) {
        supportStatus = strings["TagMismatch"].toString();
        emit updated();
        return;
      }
      applySync(data, false);
      return;
    }
    // A packaged helper may start without its optional WebEngine libraries.
    if (support.exitStatus() == QProcess::NormalExit && support.exitCode() == 127) {
      missingSupport();
      return;
    }
    const auto data = QJsonDocument::fromJson(output).toVariant().toMap();
    if (data.isEmpty() || data.contains("error") ||
        support.exitStatus() != QProcess::NormalExit || support.exitCode() != 0) {
      auto error = data.value("error").toString();
      if (support.exitStatus() == QProcess::CrashExit)
        error = "renderer";
      if (error == "browser") {
        supportStatus.clear();
        emit updated();
        emit browserImportRequested(true);
        return;
      }
      supportStatus = strings[Support::failureLabel(error)].toString();
      emit updated();
      return;
    }
    applySync(data, false);
  }
  bool savePhoto(const QByteArray &png) {
    if (png.isEmpty() || png.size() > Support::maxPhotoBytes)
      return false;
    auto dir =
        QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation) +
        "/" + deviceId;
    if (!QDir().mkpath(dir))
      return false;
    auto path = dir + "/device.png";
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly) || file.write(png) != png.size() ||
        !file.commit())
      return false;
    // Change the source URL when replacing a cached image in this session.
    auto url = QUrl::fromLocalFile(path);
    url.setFragment(QString::fromLatin1(
        QCryptographicHash::hash(png, QCryptographicHash::Sha256).toHex()));
    device["photo"] = url;
    return true;
  }
  void applySync(QVariantMap data, bool pasted) {
    if (data.value("key").toString() != Support::key(tag) ||
        !Support::matches(readings.value("model").toString(),
                          data.value("name").toString())) {
      supportStatus = strings["TagMismatch"].toString();
      emit updated();
      return;
    }
    if (pasted && data.contains("png")) {
      supportStatus = savePhoto(data.value("png").toByteArray())
                          ? "Device image saved. Warranty unchanged."
                          : "Could not save the device image.";
      storeDevice();
      return;
    }
    if (!pasted) {
      device["name"] = data["name"];
      device["synced"] = data["synced"];
    }
    bool verified =
        QDate::fromString(data["until"].toString(), Qt::ISODate).isValid();
    if (verified) {
      device["plan"] = data["plan"];
      device["since"] = data["since"];
      device["until"] = data["until"];
      device["source"] = pasted ? "Imported text" : "Dell Support";
      device["checked"] = data["synced"];
    }
    const auto image = data.value("image").toString();
    syncing = !image.isEmpty();
    const auto summary = [this, pasted, verified](bool photo) {
      if (pasted)
        return QString("Warranty imported.") +
               (photo ? " Device image saved." : " Local image retained.");
      return strings["DeviceSynced"].toString() +
             strings[photo ? "WithProductImage" : "LocalImageRetained"]
                 .toString() +
             strings[verified ? "WarrantyUpdated" : "WarrantyRetained"]
                 .toString();
    };
    supportStatus = summary(false);
    if (!syncing) {
      storeDevice();
      return;
    }
    // Commit coverage independently of the optional CDN request.
    storeDevice();
    supportStatus += " " + strings["LoadingPhoto"].toString();
    emit updated();
    Support::downloadPhoto(
        this, image, [this, id = deviceId, summary](QByteArray png) {
          syncing = false;
          if (id != deviceId) {
            supportStatus.clear();
            emit updated();
            return;
          }
          if (savePhoto(png)) {
            supportStatus = summary(true);
            storeDevice();
          } else {
            supportStatus = summary(false);
            if (!webView2())
              supportStatus +=
                  " Copy the image in your browser and paste it separately.";
            emit updated();
          }
        });
  }
  void launchSupport() {
    awaitTag = false;
    if (state.value("active").toBool() || !Support::validTag(tag)) {
      syncing = false;
      emit updated();
      return;
    }
    if (webView2()) {
      const QString folder =
          QCoreApplication::applicationDirPath() + "/Support";
      support.setWorkingDirectory(folder);
      support.start(folder + "/DellSupportView.exe", QStringList{});
      return;
    }
    if (syncMode == "paste") {
      syncing = false;
      emit updated();
      emit browserImportRequested(false);
      return;
    }
    const auto model = readings.value("model").toString().trimmed();
    if (model.isEmpty()) {
      syncing = false;
      supportStatus = strings["DeviceMismatch"].toString();
      emit updated();
      return;
    }
    support.start(QCoreApplication::applicationDirPath() +
                      "/dell-control-support",
                  QStringList{});
    const QJsonObject request{{"tag", tag}, {"model", model}, {"locale", localeCode}};
    support.write(QJsonDocument(request).toJson(QJsonDocument::Compact) + "\n");
    support.closeWriteChannel();
  }
  Q_PROPERTY(bool busy READ busy NOTIFY updated)
  Q_PROPERTY(bool trayAvailable READ trayAvailable CONSTANT)
  Q_PROPERTY(QString logo READ logo CONSTANT)
  QSystemTrayIcon tray;
  Transport *transport = Transport::create(this);
  QTimer poll, stale;
  QVariantMap readings, state, levels;
  QString message;
  bool pending = false, polling = false, probing = false;

  bool triedProbe = false;
  void markOffline() {
    // A transport failure is not an acknowledgement from the guard.
    const bool unconfirmed = state.value("active").toBool() ||
                             state.value("restore_failed").toBool();
    state.clear();
    if (unconfirmed)
      state["restore_failed"] = true;
    triedProbe = false;
    if (!levels.isEmpty()) {
      levels.clear();
      emit discovered();
    }
  }
  void autoProbe() {
    if (!triedProbe && !busy() && levels.isEmpty() &&
        readings.value("module").toBool() &&
        state.value("version").toInt() >= 4 &&
        !state.value("active").toBool() &&
        !state.value("restore_failed").toBool() &&
        !QCoreApplication::arguments().contains("--smoke-test"))
      probe();
  }
  void request(QString method, QVariantMap plan = {}) {
    const bool action = method != "State" && method != "Probe";
    if (action && pending)
      return;
    if (action) {
      pending = true;
      message.clear();
      emit updated();
    }
    if (method == "State")
      polling = true;
    if (method == "Probe")
      probing = true;
    if ((method == "Start" || method == "Apply") &&
        state.value("version").toInt() >= 3)
      plan["desktop"] = true;
    transport->send(method, plan);
  }
  void receive(const QString &method, const QVariantMap &obj,
               const QString &error) {
    const bool action = method != "State" && method != "Probe";
    if (action)
      pending = false;
    if (method == "State")
      polling = false;
    if (method == "Probe")
      probing = false;
    if (!error.isEmpty()) {
      if (method == "ServiceTag") {
        supportStatus = strings["TagUnavailable"].toString();
        syncing = false;
        awaitTag = false;
      }
      if (method == "State") {
        markOffline();
      } else if (error != "SensorTimeout")
        message = error;
    } else {
      if (method == "Diagnostics") {
        trace = obj;
        emit traceChanged();
        if (copyAfterTrace)
          emit copyReady();
      } else if (method == "ServiceTag") {
        const auto value = obj.value("tag").toString().trimmed().toUpper();
        if (!Support::validTag(value)) {
          syncing = awaitTag = false;
          supportStatus = strings["TagUnavailable"].toString();
          emit updated();
          return;
        }
        tag = value;
        auto local = device;
        auto oldId = deviceId;
        loadDevice();
        if (oldId == localId().section('/', 1) && device.isEmpty() &&
            !local.isEmpty()) {
          device = local;
          storeDevice();
        }
        if (awaitTag)
          launchSupport();
      } else if (method == "Probe") {
        levels = obj;
        message.clear();
        emit discovered();
      } else {
        state = obj;
        auto activeTables = obj.value("tables").toMap();
        if (!activeTables.isEmpty() && activeTables != levels) {
          levels = activeTables;
          emit discovered();
        }
      }
    }
    emit updated();
    if (method == "State")
      autoProbe();
  }

public:
  void setLanguage(int i) {
    if (i < 0 || i >= codes.size() || i == selectedLanguage)
      return;
    selectedLanguage = i;
    auto code = codes[i];
    if (!QCoreApplication::arguments().contains("--smoke-test")) {
      QSettings().setValue("ui/locale", code);
#ifdef Q_OS_WIN
      // The existing WebView2 helper reads the Windows application's
      // preference.
      QSettings("HKEY_CURRENT_USER\\Software\\DellControl",
                QSettings::NativeFormat)
          .setValue("Language", code);
#endif
    }
    if (!i) {
      auto loc = QLocale::system();
      code =
          loc.language() == QLocale::Chinese
              ? (loc.script() == QLocale::TraditionalChineseScript ? "zh-Hant"
                                                                   : "zh-Hans")
              : loc.name().left(2);
    }
    localeCode = codes.contains(code) ? code : "en";
    strings = catalog("en");
    if (codes.contains(code) && code != "en")
      strings.insert(catalog(code));
    emit languageChanged();
  }
  int language() const { return selectedLanguage; }
  bool animations() const {
    return QApplication::style()->styleHint(QStyle::SH_Widget_Animate);
  }
  Q_SCRIPTABLE Q_INVOKABLE void Show() {
    if (!window)
      return;
    if (window->visibility() == QWindow::Minimized)
      window->showNormal();
    else
      window->show();
    window->raise();
    window->requestActivate();
  }
  Q_INVOKABLE void diagnostics(bool copy = false) {
    copyAfterTrace = copy;
    if (!busy() && state.value("version").toInt() >= 3)
      request("Diagnostics");
  }
  Q_INVOKABLE void saveReport(const QString &text) {
    const auto name = QFileDialog::getSaveFileName(
        nullptr, strings["DiagnosticsTitle"].toString(), "DellControl.txt",
        "Text (*.txt)");
    if (name.isEmpty())
      return;
    QSaveFile f(name);
    auto bytes = text.toUtf8();
    if (!f.open(QIODevice::WriteOnly) || f.write(bytes) != bytes.size() ||
        !f.commit()) {
      message = f.errorString();
      emit updated();
    }
  }
  bool webView2() const { return Transport::usesWebView2(); }
  bool trayAvailable() const {
    return QSystemTrayIcon::isSystemTrayAvailable();
  }
  QString logo() const {
    QFile f(":/dell.path");
    if (!f.open(QIODevice::ReadOnly))
      return {};
    return QString::fromUtf8(f.readAll()).trimmed();
  }
  QString serviceTag() const { return tag; }
  // Read a single user-initiated paste. Keep only validated fields for review.
  Q_INVOKABLE QVariantMap pasteCoverage() {
    pendingCoverage.clear();
    if (syncing || !Support::validTag(tag))
      return {};
    const auto *mime = QApplication::clipboard()->mimeData();
    if (!mime)
      return {{"error", "The clipboard is empty."}};
    const auto text = mime->text();
    auto model = readings.value("model").toString();
    if ((text.trimmed().isEmpty() || text.startsWith("https://")) &&
        (mime->hasImage() || mime->hasFormat("image/png")) &&
        !text.contains('\n')) {
      const auto png = Support::pastedPhoto(mime);
      if (png.isEmpty())
        return {{"error", "Copy a smaller device image and try again."}};
      pendingCoverage = {
          {"key", Support::key(tag)}, {"name", model}, {"png", png}};
      auto thumb =
          QImage::fromData(png, "PNG")
              .scaled(260, 160, Qt::KeepAspectRatio, Qt::SmoothTransformation);
      QBuffer preview;
      preview.open(QIODevice::WriteOnly);
      thumb.save(&preview, "PNG");
      return {
          {"thumbnail", "data:image/png;base64," +
                            QString::fromLatin1(preview.data().toBase64())}};
    }
    QString error;
    pendingCoverage = Support::coverageFromText(tag, model, text, &error);
    if (pendingCoverage.isEmpty())
      return {{"error", error}};
    const auto image = Support::browserPhoto(mime->html(), tag);
    if (!image.isEmpty())
      pendingCoverage["image"] = image;
    return {{"hasImage", !image.isEmpty()},
            {"plan", pendingCoverage["plan"]},
            {"since", pendingCoverage["since"]},
            {"until", pendingCoverage["until"]}};
  }
  Q_INVOKABLE void discardCoverage() { pendingCoverage.clear(); }
  Q_INVOKABLE bool importCoverage() {
    if (syncing || pendingCoverage.isEmpty() ||
        pendingCoverage.value("key") != Support::key(tag) ||
        !Support::matches(readings.value("model").toString(),
                          pendingCoverage.value("name").toString()))
      return false;
    applySync(pendingCoverage, true);
    discardCoverage();
    return true;
  }
  Q_INVOKABLE void syncDevice(QString mode) {
    if (syncing || busy() || state.value("active").toBool() ||
        (mode != "paste" && mode != "embedded"))
      return;
    if (webView2() && mode != "embedded")
      return;
    syncMode = mode;
    discardCoverage();
    syncing = true;
    supportStatus.clear();
    emit updated();
    if (!Support::validTag(tag)) {
      awaitTag = true;
      request("ServiceTag");
    } else
      launchSupport();
  }
  Q_INVOKABLE bool validDate(QString value) const {
    return value.isEmpty() ||
           QDate::fromString(value, Qt::ISODate).toString(Qt::ISODate) == value;
  }
  Q_INVOKABLE void coverage(QString plan, QString since, QString until) {
    if (plan.trimmed().isEmpty() || !validDate(since) || !validDate(until) ||
        (!until.isEmpty() && since > until))
      return;
    device["plan"] = plan.trimmed();
    device["since"] = since;
    device["until"] = until;
    device["source"] = "ManuallyVerified";
    device["checked"] = QDate::currentDate().toString(Qt::ISODate);
    supportStatus.clear();
    storeDevice();
  }
  Q_INVOKABLE void readTag() { request("ServiceTag"); }
  Q_INVOKABLE void copy(QString text) {
    QApplication::clipboard()->setText(text);
  }
  Q_INVOKABLE void alert(QString text) {
    if (trayAvailable())
      tray.showMessage("Dell Control", text, QSystemTrayIcon::Warning);
    else
      QApplication::beep();
  }
  Q_INVOKABLE void profile(QString mode) {
    request("Profile", {{"mode", mode}});
  }
  Q_INVOKABLE void restore() {
    request(state.value("active").toBool() ? "Stop" : "Auto");
  }
  Q_INVOKABLE void apply(QVariantMap plan) { request("Apply", plan); }
  void setupTray(QQuickWindow *window, TrayMenu *menu) {
    this->window = window;
    if (!trayAvailable())
      return;
    tray.setIcon(QApplication::windowIcon());
    connect(&tray, &QSystemTrayIcon::activated, this, [this](auto reason) {
      if (reason == QSystemTrayIcon::Trigger ||
          reason == QSystemTrayIcon::DoubleClick)
        Show();
    });
    auto open = menu->addAction("", this, &Backend::Show);
    auto restore = menu->addAction("", this, &Backend::restore);
    menu->addSeparator();
    auto exit = menu->addAction(
        "", window, [window] { QMetaObject::invokeMethod(window, "exitApp"); });
#ifdef Q_OS_WIN
    menu->configure(window, open, restore, exit);
#endif
    auto translate = [this, open, restore, exit] {
      open->setText(strings["OpenApp"].toString());
      restore->setText(strings["BiosAuto"].toString());
      exit->setText(strings["ExitApp"].toString());
    };
    translate();
    connect(this, &Backend::languageChanged, menu, translate);
    auto updateRestore = [this, restore] {
      restore->setVisible(state.value("active").toBool() ||
                          state.value("restore_failed").toBool());
      restore->setEnabled(state.contains("active") && !busy());
    };
    updateRestore();
    connect(this, &Backend::updated, menu, updateRestore);
#ifdef Q_OS_WIN
    // Explicitly show the styled widget. A native tray menu can bypass
    // QMenu painting and keep hidden actions in the wrong order.
    connect(&tray, &QSystemTrayIcon::activated, menu, [menu](auto reason) {
      if (reason == QSystemTrayIcon::Context)
        menu->showAtCursor();
    });
#else
    tray.setContextMenu(menu);
#endif
    auto refreshTray = [this] {
      QStringList lines{"Dell Control"};
      auto temps = readings.value("temperatures_C").toMap();
      if (temps.contains("temp1"))
        lines << temps["temp1"].toString() + " °C";
      auto watts = state.value("power_W").toMap();
      if (!watts.contains("package-0"))
        watts = readings.value("power_W").toMap();
      if (watts.contains("package-0"))
        lines << watts["package-0"].toString() + " W";
      if (this->window)
        lines << this->window->property("statusText").toString();
      auto fans = readings.value("fans").toMap();
      for (auto k : fans.keys())
        lines << k + ": " + fans[k].toMap().value("rpm").toString() + " RPM";
      tray.setToolTip(lines.join("\n"));
    };
    connect(this, &Backend::sampled, this, refreshTray);
    connect(this, &Backend::updated, this, refreshTray);
    tray.show();
  }
  Backend() {
    connect(&support, &QProcess::finished, this, &Backend::finishSync);
    connect(&support, &QProcess::errorOccurred, this, [this](auto err) {
      if (err == QProcess::FailedToStart)
        missingSupport();
    });
    for (int i = 1; i < codes.size(); ++i)
      languageNames.append(catalog(codes[i])["language"].toString());
    QString fallback = "system";
#ifdef Q_OS_WIN
    fallback = QSettings("HKEY_CURRENT_USER\\Software\\DellControl",
                         QSettings::NativeFormat)
                   .value("Language", fallback)
                   .toString();
#endif
    setLanguage(
        qMax(0, int(codes.indexOf(
                    QSettings().value("ui/locale", fallback).toString()))));
  }
  void startMonitoring() {
#ifdef Q_OS_WIN
    // Display local identity before the first WMI response. Never seed
    // sensors, service tag, firmware capabilities or ownership from this.
    QSettings bios("HKEY_LOCAL_MACHINE\\HARDWARE\\DESCRIPTION\\System\\BIOS",
                   QSettings::NativeFormat);
    QSettings cpu("HKEY_LOCAL_MACHINE\\HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0",
                  QSettings::NativeFormat);
    QVariantMap machine{{"cpu", cpu.value("ProcessorNameString").toString().trimmed()}};
    ULONGLONG kb = 0;
    if (GetPhysicallyInstalledSystemMemory(&kb) && kb)
      machine["memory_GiB"] = qRound64(10.0 * kb / (1024 * 1024)) / 10.0;
    readings = {{"model", bios.value("SystemProductName").toString().trimmed()},
                {"bios", bios.value("BIOSVersion").toString().trimmed()},
                {"machine", machine}, {"initializing", true}};
#endif
    stale.setSingleShot(true);
    connect(&stale, &QTimer::timeout, this, [this] {
      readings["temperatures_C"] = QVariantMap{};
      readings["power_W"] = QVariantMap{};
      readings["batteries"] = QVariantMap{};
      auto fans = readings.value("fans").toMap();
      for (auto it = fans.begin(); it != fans.end(); ++it) {
        auto item = it.value().toMap();
        item.remove("rpm");
        it.value() = item;
      }
      readings["fans"] = fans;
      message = strings["SensorTimeout"].toString();
      emit sampled();
      emit updated();
    });
    connect(transport, &Transport::reply, this, &Backend::receive);
    connect(transport, &Transport::sample, this,
            [this](const QVariantMap &sample) {
              stale.start(6500);
              if (message == strings["SensorTimeout"].toString()) {
                message.clear();
                emit updated();
              }
              if (readings.value("module").toBool() &&
                  !sample.value("module").toBool()) {
                triedProbe = false;
                levels.clear();
                emit discovered();
              }
              readings = sample;
              if (deviceId.isEmpty())
                loadDevice();
              emit sampled();
              autoProbe();
            });
    connect(transport, &Transport::disconnected, this,
            [this](const QString &error) {
              stale.stop();
#ifdef Q_OS_WIN
              // Drop live values and ownership, but keep the local identity
              // for the device card and any in-flight warranty validation.
              readings = {{"model", readings.value("model")},
                          {"bios", readings.value("bios")},
                          {"machine", readings.value("machine")}};
              markOffline();
#else
              // The Linux monitoring subprocess is independent of D-Bus.
              readings.clear();
#endif
              message = error == "SensorTimeout" ? strings[error].toString() : error;
              emit sampled();
              emit updated();
            });
    transport->start();
    connect(&poll, &QTimer::timeout, this, [this] {
      if (!polling && !pending && !probing)
        request("State");
    });
    poll.start(950);
    request("State");
  }
  ~Backend() override {
    support.disconnect(this);
    if (support.state() != QProcess::NotRunning) {
      support.kill();
      support.waitForFinished(1000);
    }
  }
  QVariantMap data() const { return readings; }
  QVariantMap session() const { return state; }
  QVariantMap tables() const { return levels; }
  QString error() const { return message; }
  bool busy() const { return pending || probing; }
  Q_INVOKABLE void probe() {
    if (busy())
      return;
    if (state.value("version").toInt() < 4) {
      message = "Upgrade and restart dell-control.service for password-free "
                "detection.";
    } else {
      triedProbe = true;
      request("Probe");
    }
    emit updated();
  }
  Q_INVOKABLE void start(QVariantMap plan) { request("Start", plan); }
  Q_INVOKABLE void stop() { request("Stop"); }
signals:
  void browserImportRequested(bool openBrowser);
  void deviceChanged();
  void languageChanged();
  void traceChanged();
  void copyReady();
  void sampled();
  void updated();
  void discovered();
};

int main(int argc, char **argv) {
  QApplication app(argc, argv);
  app.setDesktopFileName("dell-control");
  app.setWindowIcon(QIcon(":/control.ico"));
  app.setOrganizationName("DellControl");
  app.setApplicationName("Dell Control");
  QQuickStyle::setStyle("Basic");
  const bool smoke = app.arguments().contains("--smoke-test");
  TrayMenu menu;
  Backend backend;
  if (!smoke && !Transport::claimWindow(&backend))
    return 0;
#ifdef Q_OS_WIN
  backend.startMonitoring();
#endif
  QQmlApplicationEngine engine;
  engine.setInitialProperties({{"backend", QVariant::fromValue(&backend)}});
  engine.load(QUrl("qrc:/Main.qml"));
  if (engine.rootObjects().isEmpty())
    return 1;
#ifndef Q_OS_WIN
  backend.startMonitoring();
#endif
  if (!smoke)
    backend.setupTray(
        qobject_cast<QQuickWindow *>(engine.rootObjects().first()), &menu);
  if (smoke) {
    QTimer::singleShot(1800, &app, [&] {
      auto win = qobject_cast<QQuickWindow *>(engine.rootObjects().first());
      int page = app.arguments().last().toInt();
      if (page == 5) {
        page = 1;
        QMetaObject::invokeMethod(win, "configure",
                                  Q_ARG(QVariant, QVariant(4)));
      }
      if (page == 6 || page == 7) {
        win->setProperty("page", 1);
        if (page == 6)
          QMetaObject::invokeMethod(win, "review",
                                    Q_ARG(QVariant, QVariant(true)));
        else
          QMetaObject::invokeMethod(win, "showDiagnostics");
      } else
        win->setProperty("page", page);
      QTimer::singleShot(400, &app, [&, win] {
        app.exit(win->grabWindow().save("preview.png") &&
                         !backend.data().isEmpty() &&
                         !backend.data().value("initializing").toBool()
                     ? 0
                     : 2);
      });
    });
  }
  return app.exec();
}
#include "main.moc"
