#include "battery.h"
#include "catalog.h"
#include "dellcatalog.h"
#include "productphoto.h"
#include "transport.h"
#include "update.h"
#include "windowsupport.h"
#include <QApplication>
#include <QClipboard>
#include <QCryptographicHash>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QFileDialog>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocale>
#include <QMap>
#include <QMenu>
#include <QMessageBox>
#include <QDateTime>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QPainter>
#include <QPainterPath>
#include <QVersionNumber>
#include <QPointer>
#include <QProcess>
#include <QProcessEnvironment>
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
#include <QtCore/qt_windows.h>
#else
#include <unistd.h>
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
  Q_PROPERTY(QVariantList batteryHistory READ batteryHistory NOTIFY batteryHistoryChanged)
  Battery::Monitor battery;
  QVariantList batteryHistory() const { return battery.history(); }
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
#ifdef Q_OS_LINUX
  Q_PROPERTY(QString dbdResult MEMBER dbdResult NOTIFY updated)
  Q_PROPERTY(QVariantMap dbdBoot MEMBER dbdBoot NOTIFY updated)
  Q_PROPERTY(QString dbdOperation MEMBER dbdOperation NOTIFY updated)
  Q_PROPERTY(QString dbdError MEMBER dbdError NOTIFY updated)
  Q_PROPERTY(bool dbdStaged MEMBER dbdStaged NOTIFY updated)
  QString dbdResult;
  QString dbdPath;
  QByteArray dbdExpectedHash;
  static QByteArray dbdHash(const QString &target) {
    static const QMap<QString, QByteArray> hashes{
        {"DBD4", "1c963b1e4598555526384c077e6920b363460b63c00908c7464461a4698335c2"},
        {"DBD5", "7263ff0b48d9388037d2bab80d8df3ff5e52cb197567acd72bc3544bea93b500"},
        {"DBD6", "dee7bc422d27baab1b699e31366520cc7d2dbf07ad246344c86b8a17b1b4ec80"},
        {"DBD7", "dcd2dbb532949f32e57fd97525d5010e2cc009b0f853c841814ba8608bae3dd2"},
    };
    return hashes.value(target);
  }
  QVariantMap dbdBoot;
  QString dbdOperation, dbdError;
  bool dbdStaged = false;
  bool powerPolicyIdle() const {
    return !busy() && dbdPath.isEmpty() && dbdOperation.isEmpty() &&
           state.contains("active") && !state.value("active").toBool() &&
           !state.value("restore_failed").toBool();
  }
#endif
  Q_PROPERTY(QString releaseStatus MEMBER releaseStatus NOTIFY releaseChanged)
  Q_PROPERTY(QVariantMap updateInfo READ updateInfo NOTIFY releaseChanged)
  QNetworkAccessManager releaseNetwork;
  Updates::Updater updater{&releaseNetwork};
  QString handoff, releaseNotes;
  QString skippedTag = QSettings().value("updates/skipped").toString();
  bool handoffFailed = false;
  QVariantMap updateInfo() const {
    auto info = updater.info();
    info["notes"] = releaseNotes;
    info["skipped"] = !skippedTag.isEmpty() && skippedTag == releaseStatus;
    if (!handoff.isEmpty())
      info["phase"] = "restoring";
    else if (handoffFailed && updater.ready())
      info["phase"] = "blocked";
    return info;
  }
  void finishHandoff(bool safe) {
    handoff.clear();
    handoffFailed = !safe;
    if (safe)
      updater.install(strings);
    emit releaseChanged();
    emit updated();
  }
  // Consent is per running session. Disconnection also revokes it.
  Q_PROPERTY(bool powerConsent READ hasPowerConsent NOTIFY settingsChanged)
  bool acknowledgedRisk = false;
  bool hasPowerConsent() const { return acknowledgedRisk; }
  Q_PROPERTY(QVariantMap dellSettings MEMBER dellSettings NOTIFY settingsChanged)
  Q_PROPERTY(QString settingsOperation MEMBER settingsOperation NOTIFY settingsChanged)
  Q_PROPERTY(QVariantMap dellUpdates MEMBER dellUpdates NOTIFY dellUpdatesChanged)
  DellCatalog::Scanner dellScanner;
  QVariantMap dellSettings, dellUpdates;
  QString settingsOperation;
  void finishSettings(const QVariantMap &result) {
    settingsOperation.clear();
    dellSettings = result;
    emit settingsChanged();
  }
  Q_PROPERTY(QVariantMap charge MEMBER charge NOTIFY chargeChanged)
  Q_PROPERTY(QString chargeOperation MEMBER chargeOperation NOTIFY chargeChanged)
  QVariantMap charge;
  QString chargeOperation;
  QElapsedTimer chargeAge;
  void finishCharge(QVariantMap result) {
    chargeOperation.clear();
    charge = result;
    chargeAge.restart();
    emit chargeChanged();
  }
  QString releaseStatus;
  int lastWatts = -1;
  static QIcon adapterIcon(int watts) {
    const auto original = QApplication::windowIcon();
    if (watts <= 0 || watts > 1000)
      return original;
    // The shell owns the tray cell. Keep the badge inside each native size
    // and fit the glyph outlines rather than scaling a low-DPI screenshot.
    QFont font = QApplication::font();
    font.setPixelSize(32);
    font.setWeight(QFont::Bold);
    QPainterPath label;
    label.addText(0, 0, font, QString::number(watts) + "W");
    const QRectF ink = label.boundingRect();
    QIcon icon;
    for (int size : {16, 20, 24, 28, 32, 40, 48, 64}) {
      QPixmap map(size, size);
      map.fill(Qt::transparent);
      QPainter paint(&map);
      paint.setRenderHint(QPainter::Antialiasing);
      paint.setRenderHint(QPainter::SmoothPixmapTransform);
      const int logo = qRound(size * .81);
      original.paint(&paint, (size - logo) / 2, 0, logo, logo);
      const int height = qRound(size * .44);
      const int pad = qMax(1, qRound(size * .065));
      const int width = qMin(size, qRound((height - 2 * pad) * ink.width() / ink.height()) + 2 * pad);
      const QRectF badge((size - width) / 2., size - height, width, height);
      paint.setPen(Qt::NoPen);
      paint.setBrush(QColor("#073957"));
      paint.drawRoundedRect(badge, height * .36, height * .36);
      paint.translate(badge.x() + pad, badge.y() + pad);
      paint.scale((width - 2 * pad) / ink.width(), (height - 2 * pad) / ink.height());
      paint.translate(-ink.topLeft());
      paint.fillPath(label, Qt::white);
      paint.end();
      icon.addPixmap(map);
    }
    return icon;
  }
#ifdef Q_OS_WIN
  Q_PROPERTY(QString startupState MEMBER startupState NOTIFY startupChanged)
  Q_PROPERTY(bool startupBusy MEMBER startupBusy NOTIFY startupChanged)
  Q_PROPERTY(bool startupError MEMBER startupError NOTIFY startupChanged)
  Q_PROPERTY(QString startupPath READ startupPath CONSTANT)
  QString startupState;
  bool startupBusy = false, startupError = false;
  void finishStartup(QProcess *process, bool ok) {
    QString value = QString::fromUtf8(process->readAllStandardOutput()).trimmed();
    startupError = !ok || (value != "on" && value != "off" && value != "other");
    if (!startupError)
      startupState = value;
    startupBusy = false;
    process->deleteLater();
    emit startupChanged();
  }
#endif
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
    if (!handoff.isEmpty())
      finishHandoff(false);
    // A transport failure is not an acknowledgement from the guard.
    const bool unconfirmed = state.value("active").toBool() ||
                             state.value("restore_failed").toBool();
    state.clear();
#ifdef Q_OS_LINUX
    state["service_unavailable"] = true;
#endif
    acknowledgedRisk = false;
    finishSettings({});
    charge.clear();
    chargeAge.invalidate();
    chargeOperation.clear();
    emit chargeChanged();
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
    if ((updater.locked() && method != "State") || (!handoff.isEmpty() && method != handoff))
      return;
    const bool action = method != "State" && method != "Probe";
    if (action && (pending || chargeOperation == "writing" || settingsOperation == "writing"))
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
    if (method == "DellSettings") {
      if (settingsOperation.isEmpty()) return;
      if (!error.isEmpty())
        finishSettings({{"status", "failed"}});
      else if (obj.value("status") != "pending")
        finishSettings(obj);
      emit updated();
      return;
    }
#ifdef Q_OS_LINUX
    if (method == "DbdBoot" || method == "DbdReboot") {
      if (dbdOperation.isEmpty())
        return;
      const bool readOnly = dbdOperation == "status";
      if (!readOnly)
        pending = false;
      dbdError = error;
      if (method == "DbdBoot" && error.isEmpty()) {
        dbdStaged = !readOnly;
        dbdBoot = obj;
      }
      dbdOperation.clear();
      emit updated();
      return;
    }
    if (method == "DbdArchive") {
      if (dbdPath.isEmpty())
        return;
      QFile file(dbdPath);
      dbdPath.clear();
      const auto expected = dbdExpectedHash;
      dbdExpectedHash.clear();
      dbdResult = "failed";
      const auto bytes = QByteArray::fromBase64(
          obj.value("archive").toByteArray(), QByteArray::AbortOnBase64DecodingErrors);
      // Only save the deterministic, reviewed archive. Never overwrite a file.
      if (error.isEmpty() && !expected.isEmpty() &&
          QCryptographicHash::hash(bytes, QCryptographicHash::Sha256).toHex() == expected &&
          file.open(QIODevice::WriteOnly | QIODevice::NewOnly)) {
        if (file.write(bytes) == bytes.size() && file.flush())
          dbdResult = "saved";
        else
          file.remove();
      }
      emit updated();
      return;
    }
#endif
    if (method == "Charge") {
      // Charge acknowledgements do not complete a pending fan command.
      if (chargeOperation.isEmpty())
        return;
      if (!error.isEmpty())
        finishCharge({{"status", "failed"}});
      else if (obj.value("status") != "pending")
        finishCharge(obj);
      emit updated();
      return;
    }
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
        if (method == "State" && state.contains("dell_settings") && !settingsOperation.isEmpty())
          finishSettings(state.take("dell_settings").toMap());
        if (method == "State" && state.contains("charge"))
          finishCharge(state.take("charge").toMap());
        auto activeTables = obj.value("tables").toMap();
        if (!activeTables.isEmpty() && activeTables != levels) {
          levels = activeTables;
          emit discovered();
        }
      }
    }
    if (method == "Profile")
      emit profileFinished(error.isEmpty());
    if (method == handoff) {
      // Only an explicit inactive response can authorize the installer.
      finishHandoff(Updates::handoffConfirmed(obj, method == "Stop", error));
    }
    emit updated();
    if (method == "State") {
      autoProbe();
#ifdef Q_OS_WIN
      // Warm the in-memory cache after monitoring is online, never before
      // the first sample or during a fan session.
      if (charge.isEmpty() && state.contains("active") && !readings.value("model").toString().isEmpty()
          && !QCoreApplication::arguments().contains("--smoke-test"))
        chargeLimit(-1, -1);
#endif
    }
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
#ifdef Q_OS_WIN
  QString startupPath() const {
    return QDir::toNativeSeparators(QCoreApplication::applicationFilePath());
  }
  Q_INVOKABLE void startup(const QString &mode) {
    if (startupBusy || (mode != "status" && mode != "on" && mode != "off") ||
        QCoreApplication::arguments().contains("--smoke-test"))
      return;
    QFile script(":/startup.ps1");
    wchar_t system[MAX_PATH];
    const auto length = GetSystemDirectoryW(system, MAX_PATH);
    if (!length || length >= MAX_PATH || !script.open(QIODevice::ReadOnly)) {
      startupError = true;
      emit startupChanged();
      return;
    }
    startupBusy = true;
    startupError = false;
    emit startupChanged();
    auto job = new QProcess(this);
    const auto shell = QString::fromWCharArray(system) + "/WindowsPowerShell/v1.0";
    auto env = QProcessEnvironment::systemEnvironment();
    env.insert("DELL_CONTROL_EXE", startupPath());
    env.insert("DELL_CONTROL_STARTUP", mode);
    env.insert("PSModulePath", QDir::toNativeSeparators(shell + "/Modules"));
    job->setProcessEnvironment(env);
    job->setWorkingDirectory(shell);
    connect(job, &QProcess::finished, this, [this, job](int code, auto status) {
      finishStartup(job, status == QProcess::NormalExit && !code);
    });
    connect(job, &QProcess::errorOccurred, this, [this, job](auto error) {
      if (error == QProcess::FailedToStart)
        finishStartup(job, false);
    });
    QTimer::singleShot(20000, job, [job] {
      if (job->state() != QProcess::NotRunning)
        job->kill();
    });
    job->start(shell + "/powershell.exe", {"-NoProfile", "-NonInteractive",
               "-Command", QString::fromUtf8(script.readAll())});
  }
#endif
  Q_INVOKABLE void setPowerConsent(bool accept) {
    if (accept && !state.contains("active")) return;
    acknowledgedRisk = accept;
    emit settingsChanged();
  }
  Q_INVOKABLE void configureDell(const QString &key, const QString &value, const QString &expected) {
    const bool query = key.isEmpty() && value.isEmpty() && expected.isEmpty();
    static const QStringList keyboard = {"light", "lightExt", "timeoutAc", "timeoutBattery",
                                         "fnLock", "fnMode", "fnBehavior"};
    if (!query && !acknowledgedRisk && !keyboard.contains(key)) return;
    if ((!query && (key.isEmpty() || value.isEmpty() || expected.isEmpty() ||
                    state.value("active").toBool() || state.value("restore_failed").toBool())) ||
        !settingsOperation.isEmpty() || !chargeOperation.isEmpty() || busy() || !state.contains("active"))
      return;
    settingsOperation = query ? "reading" : "writing";
    emit settingsChanged();
    emit updated();
    QVariantMap plan;
    if (!query)
      plan = {{"key", key}, {"value", value}, {"expected", expected}};
    transport->send("DellSettings", plan);
  }
  Q_INVOKABLE void checkDellUpdates() {
    if (dellUpdates.value("status") == "checking" || updater.locked())
      return;
    dellUpdates = {{"status", "checking"}};
    emit dellUpdatesChanged();
    dellScanner.start();
  }
  Q_INVOKABLE void chargeLimit(int start, int stop) {
    const bool query = start == -1 && stop == -1;
    if (!chargeOperation.isEmpty() || !settingsOperation.isEmpty() || busy() || !state.contains("active") ||
        state.value("active").toBool() || state.value("restore_failed").toBool())
      return;
    if (query && chargeAge.isValid() && chargeAge.elapsed() < 60000 && charge.value("status") != "failed")
      return;
    chargeOperation = query ? "reading" : "writing";
    emit chargeChanged();
    emit updated();
    // Do not set pending: the State timer must keep collecting live samples.
    transport->send("Charge", {{"start", start}, {"stop", stop}});
  }
  Q_INVOKABLE void notifyInfo(const QString &text) {
    if (tray.isVisible())
      tray.showMessage("Dell Control", text, QSystemTrayIcon::Information);
  }
  Q_INVOKABLE void downloadUpdate() { updater.download(); }
  Q_INVOKABLE void skipRelease(bool skip) {
    if (!Updates::validTag(releaseStatus) || updater.locked() || updater.downloading() ||
        updater.verifying() || !handoff.isEmpty())
      return;
    skippedTag = skip ? releaseStatus : QString();
    QSettings settings;
    if (skip) {
      settings.setValue("updates/skipped", skippedTag);
      handoffFailed = false;
      updater.discard();
    } else {
      settings.remove("updates/skipped");
      if (settings.value("updates/notified") == releaseStatus)
        settings.remove("updates/notified");
    }
    emit releaseChanged();
  }
  Q_INVOKABLE void cancelDownload() { updater.cancel(); }
  Q_INVOKABLE void installUpdate() {
    if (!updater.ready() || !handoff.isEmpty())
      return;
    if (busy() || syncing || !chargeOperation.isEmpty() || !settingsOperation.isEmpty() || !state.contains("active") ||
        state.value("restore_failed").toBool())
      return finishHandoff(false);
    handoff = state.value("active").toBool() ? "Stop" : "State";
    emit releaseChanged();
    emit updated();
    if (handoff == "Stop" || !polling)
      request(handoff);
  }
  Q_INVOKABLE void checkRelease(bool automatic) {
    if (releaseStatus == "checking" || updater.downloading() || updater.locked() || updater.verifying() ||
        !handoff.isEmpty() || (automatic && updater.ready()) ||
        QCoreApplication::arguments().contains("--smoke-test"))
      return;
    const auto now = QDateTime::currentSecsSinceEpoch();
    const auto last = QSettings().value("updates/last", 0).toLongLong();
    if (automatic && now >= last && now - last < 86400)
      return;
    releaseStatus = "checking";
    releaseNotes.clear();
    handoffFailed = false;
    updater.offer({});
    QNetworkRequest req(QUrl("https://api.github.com/repos/liuyishengalan/Neo-Dell-Control/releases/latest"));
    req.setRawHeader("User-Agent", "Neo-Dell-Control");
    req.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::SameOriginRedirectPolicy);
    req.setTransferTimeout(12000);
    auto reply = releaseNetwork.get(req);
    connect(reply, &QNetworkReply::finished, this, [this, automatic, reply, now] {
      const auto obj = QJsonDocument::fromJson(reply->readAll()).object();
      const auto tag = obj.value("tag_name").toString();
      const auto current = QCoreApplication::applicationVersion();
      releaseStatus = "failed";
      if (!reply->error() && Updates::validTag(tag) && Updates::validTag(current) &&
          !obj.value("prerelease").toBool(true) && !obj.value("draft").toBool(true)) {
        const bool newer = QVersionNumber::fromString(tag.mid(1)) > QVersionNumber::fromString(current.mid(1));
        releaseStatus = newer ? tag : "current";
        if (newer && automatic && tag == skippedTag) {
          releaseStatus.clear();
        } else if (newer) {
          releaseNotes = Updates::notes(obj.value("body").toString());
#ifdef Q_OS_WIN
          const QDir folder(QCoreApplication::applicationDirPath());
          const auto target = Updates::windowsTarget(folder.exists("DellControl.portable"),
                                                     folder.exists("DellControl.msi-install"));
#else
          const QString target = readings.value("linux_setup").toMap().value("target").toString();
#endif
          updater.offer(Updates::select(obj, target, QSysInfo::buildCpuArchitecture()));
        }
        QSettings settings;
        settings.setValue("updates/last", now);
        if (automatic && newer && Updates::shouldNotify(tag, skippedTag, settings.value("updates/notified").toString())) {
          notifyInfo(strings["NewRelease"].toString() + " " + tag);
          settings.setValue("updates/notified", tag);
        }
      }
      reply->deleteLater();
      emit releaseChanged();
    });
  }
  Q_INVOKABLE void diagnostics(bool copy = false) {
    copyAfterTrace = copy;
    if (!busy() && state.value("version").toInt() >= 3)
      request("Diagnostics");
  }
#ifdef Q_OS_LINUX
  Q_INVOKABLE QString dbdGuide() const {
    QFile guide(":/DBD.md");
    return guide.open(QIODevice::ReadOnly) ? QString::fromUtf8(guide.readAll())
                                          : QString();
  }
  Q_INVOKABLE void selectDbdBoot(const QString &mode, bool dbdOnly, bool accepted) {
    const auto info = readings.value("dbd").toMap();
    if (!info.value("exclusive").toBool() || !dbdOperation.isEmpty())
      return;
    if (mode == "status") {
      dbdBoot.clear();
      dbdError.clear();
      dbdResult.clear();
      dbdStaged = false;
      dbdOperation = mode;
      emit updated();
      transport->send("DbdBoot", {{"mode", mode}});
      return;
    }
    if (QCoreApplication::arguments().contains("--smoke-test") ||
        busy() || !dbdPath.isEmpty())
      return;
    if (mode == "stock") {
      if (!dbdBoot.value("managed").toBool())
        return;
    } else if ((mode != "once" && mode != "persistent") || !accepted ||
               !powerPolicyIdle() || !state.value("dbd_export").toBool() ||
               dbdHash(info.value("target").toString()).isEmpty() ||
               info.value("target") != dbdBoot.value("target") ||
               !dbdBoot.value("available").toBool() ||
               (!dbdOnly && !dbdBoot.value("nvidia_available").toBool())) {
      return;
    }
    dbdOperation = mode;
    dbdError.clear();
    dbdResult.clear();
    dbdStaged = false;
    request("DbdBoot", {{"mode", mode}, {"dbd_only", dbdOnly}});
  }
  Q_INVOKABLE void rebootAfterDbd() {
    if (!dbdStaged || !powerPolicyIdle() ||
        QCoreApplication::arguments().contains("--smoke-test"))
      return;
    dbdOperation = "reboot";
    dbdError.clear();
    request("DbdReboot");
  }
  Q_INVOKABLE void exportDbd() {
    const auto info = readings.value("dbd").toMap();
    const auto target = info.value("target").toString();
    const auto hash = dbdHash(target);
    if (!powerPolicyIdle() || !state.value("dbd_export").toBool() ||
        !info.value("eligible").toBool() || hash.isEmpty())
      return;
    dbdResult.clear();
    emit updated();
    dbdPath = QFileDialog::getSaveFileName(
        nullptr, strings["DbdExport"].toString(),
        QDir::home().filePath("dell-" + target.toLower() + ".cpio"), "Linux initrd (*.cpio)",
        nullptr, QFileDialog::DontConfirmOverwrite);
    if (dbdPath.isEmpty())
      return;
    dbdExpectedHash = hash;
    dbdResult = "saving";
    emit updated();
    transport->send("DbdArchive", {});
  }
#endif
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
#ifdef Q_OS_WIN
    // A hidden login window still needs an HWND to receive power broadcasts.
    window->create();
#endif
    if (!trayAvailable())
      return;
    tray.setIcon(QApplication::windowIcon());
    connect(&tray, &QSystemTrayIcon::activated, this, [this](auto reason) {
      if (reason == QSystemTrayIcon::Trigger ||
          reason == QSystemTrayIcon::DoubleClick)
        Show();
    });
    auto open = menu->addAction("", this, &Backend::Show);
    auto modes = new TrayMenu;
    auto presets = new TrayMenu;
    for (auto sub : {modes, presets}) {
      sub->setParent(menu, sub->windowFlags());
      menu->addMenu(sub);
#ifdef Q_OS_WIN
      sub->configure(window, nullptr, nullptr, nullptr);
      sub->menuAction()->setData(QChar(sub == modes ? 0xE945 : 0xE713));
#endif
    }
    connect(menu, &QMenu::aboutToShow, this, [this, modes, presets, window] {
      modes->clear();
      presets->clear();
      const QStringList codes{"balanced", "cool", "quiet", "performance"};
      const QStringList names{"Optimized", "Cool", "Quiet", "UltraPerformance"};
      const auto available = readings.value("profiles").toStringList();
      for (int i = 0; i < codes.size(); ++i) {
        auto code = codes[i];
        auto action = modes->addAction(strings[names[i]].toString(), this, [this, code] {
          if (!busy() && !state.value("restore_failed").toBool() &&
              readings.value("profiles").toStringList().contains(code))
            profile(code);
        });
        action->setEnabled(available.contains(code));
        action->setCheckable(true);
        action->setChecked(code == readings.value("profile").toString());
        if (action->isChecked())
          action->setData(QChar(0xE73E));
      }
      modes->menuAction()->setEnabled(!available.isEmpty() && !busy() && !state.value("restore_failed").toBool());
      const auto plans = window->property("trayPlans").toStringList();
      for (const auto &name : plans)
        presets->addAction(name, this, [this, name] { emit quickPlan(name); });
      presets->menuAction()->setEnabled(!plans.isEmpty() && !busy() && window->property("ready").toBool());
    });
    auto restore = menu->addAction("", this, &Backend::restore);
    menu->addSeparator();
    auto exit = menu->addAction(
        "", window, [window] { QMetaObject::invokeMethod(window, "exitApp"); });
#ifdef Q_OS_WIN
    menu->configure(window, open, restore, exit);
#endif
    auto translate = [this, open, restore, exit, modes, presets] {
      modes->setTitle(strings["ThermalMode"].toString());
      presets->setTitle(strings["Plans"].toString());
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
      const auto live = state.value("temperatures_C").toMap();
      if (live.contains("temp1"))
        temps["temp1"] = live["temp1"];
      else if (!temps.contains("temp1") && temps.contains("coretemp"))
        temps["temp1"] = temps["coretemp"];
      const int rating = readings.value("ac_online").toBool() ? state.value("adapter_W").toInt() : 0;
      const int badge = this->window && this->window->property("showAdapterBadge").toBool() ? rating : 0;
      if (lastWatts != badge) {
        tray.setIcon(adapterIcon(badge));
        lastWatts = badge;
      }
      if (rating > 0)
        lines << strings["Adapter"].toString() + " " + QString::number(rating) + " W";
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
    connect(&updater, &Updates::Updater::changed, this, [this] {
      emit releaseChanged();
      if (!updater.downloading())
        emit updated();
    });
#ifdef Q_OS_LINUX
    connect(&updater, &Updates::Updater::exiting, this, [this] {
      // The package replaces service.py, but systemd keeps the old process alive.
      auto finish = [this](bool ok) {
        if (!ok)
          QMessageBox::information(nullptr, "Dell Control", strings["ServiceUpdateWarning"].toString());
        QCoreApplication::exit(42);
      };
      if (state.value("active").toBool() || state.value("restore_failed").toBool() ||
          !state.contains("active"))
        return finish(false);
      auto service = new QProcess(this);
      connect(service, &QProcess::finished, this, [finish](int code, auto status) {
        finish(!code && status == QProcess::NormalExit);
      });
      connect(service, &QProcess::errorOccurred, this, [finish](auto error) {
        if (error == QProcess::FailedToStart)
          finish(false);
      });
      service->start("/usr/bin/systemctl", {"try-restart", "dell-control.service"});
    });
#endif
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
      battery.resetPower();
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
    connect(&dellScanner, &DellCatalog::Scanner::finished, this, [this](const QVariantMap &result) {
      dellUpdates = result;
      emit dellUpdatesChanged();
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
              if (battery.observe(readings, QDateTime::currentMSecsSinceEpoch(), QDate::currentDate()))
                emit batteryHistoryChanged();
              if (deviceId.isEmpty() && !readings.value("model").toString().isEmpty())
                loadDevice();
              emit sampled();
              autoProbe();
            });
    connect(transport, &Transport::disconnected, this,
            [this](const QString &error) {
              stale.stop();
              battery.resetPower();
#ifdef Q_OS_WIN
              // Drop live values and ownership, but keep the local identity
              // for the device card and any in-flight warranty validation.
              readings = {{"model", readings.value("model")},
                          {"bios", readings.value("bios")},
                          {"machine", readings.value("machine")}};
              markOffline();
#else
              // The monitor is independent of D-Bus. Keep the fan session
              // state, but require a fresh acknowledgement after a disconnect.
              readings.clear();
              if (acknowledgedRisk) setPowerConsent(false);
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
  bool busy() const { return pending || probing || chargeOperation == "writing" || settingsOperation == "writing" ||
                             !handoff.isEmpty() || updater.locked(); }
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
#ifdef Q_OS_WIN
  void startupChanged();
#endif
  void profileFinished(bool ok);
  void quickPlan(QString name);
  void releaseChanged();
  void settingsChanged();
  void dellUpdatesChanged();
  void chargeChanged();
  void browserImportRequested(bool openBrowser);
  void deviceChanged();
  void languageChanged();
  void traceChanged();
  void copyReady();
  void sampled();
  void batteryHistoryChanged();
  void updated();
  void discovered();
};

static bool isArmMachine() {
#ifdef Q_OS_WIN
  // Ask for the native machine even when this process runs under emulation.
  USHORT process = 0, native = 0;
  if (IsWow64Process2(GetCurrentProcess(), &process, &native))
    return native == IMAGE_FILE_MACHINE_ARM64 || native == IMAGE_FILE_MACHINE_ARMNT;
#endif
  const auto cpu = QSysInfo::currentCpuArchitecture().toLower();
  return cpu.startsWith("arm") || cpu == "aarch64" ||
         QSysInfo::buildCpuArchitecture() == "arm64";
}

static int runDesktop(int argc, char **argv) {
  QApplication app(argc, argv);
  app.setApplicationVersion(DELL_RELEASE_TAG);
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
  QVariantMap properties{{"backend", QVariant::fromValue(&backend)},
                         {"armBeta", isArmMachine()}};
#ifdef Q_OS_WIN
  if (!smoke && app.arguments().contains("--tray") && backend.trayAvailable())
    properties.insert("startHidden", true);
#endif
  engine.setInitialProperties(properties);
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
      // Keep numeric diagnostics and fan preview scenarios backward compatible.
      if (app.arguments().last() == "dell") {
        win->setProperty("page", 6);
      } else if (page == 6 || page == 7) {
        win->setProperty("page", 1);
        if (page == 6)
          QMetaObject::invokeMethod(win, "review",
                                    Q_ARG(QVariant, QVariant(true)));
        else
          QMetaObject::invokeMethod(win, "showDiagnostics");
      } else
        win->setProperty("page", page);
#ifdef Q_OS_LINUX
      if (app.arguments().last() == "dbd") {
        auto *dialog = win->findChild<QObject *>("dbdDialog");
        if (!backend.data().value("dbd").toMap().value("exclusive").toBool() ||
            !dialog || !QMetaObject::invokeMethod(dialog, "open")) {
          app.exit(2);
          return;
        }
      }
#endif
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

int main(int argc, char **argv) {
  const int result = runDesktop(argc, argv);
#ifdef Q_OS_LINUX
  // Drop the old monitor and the single-instance D-Bus registration first.
  if (result == 42) {
    execl("/usr/bin/dell-control-gui", "dell-control-gui", static_cast<char *>(nullptr));
    return 1;
  }
#endif
  return result;
}
#include "main.moc"
