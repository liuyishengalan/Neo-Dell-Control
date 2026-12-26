#include "transport.h"
#include <QCoreApplication>
#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QFileInfo>
#include <QJsonDocument>
#include <QProcess>
#include <QSysInfo>

bool Transport::usesWebView2() { return false; }

bool Transport::claimWindow(QObject *window) {
  auto bus = QDBusConnection::sessionBus();
  const QString instance = "org.dellcontrol.Window";
  if (bus.isConnected() && !bus.registerService(instance) &&
      bus.interface()->isServiceRegistered(instance).value()) {
    bus.call(
        QDBusMessage::createMethodCall(instance, "/Window", instance, "Show"),
        QDBus::NoBlock);
    return false;
  }
  bus.registerObject("/Window", window,
                     QDBusConnection::ExportScriptableInvokables);
  return true;
}

class LinuxTransport final : public Transport {
  QProcess monitor;
  void bootPolicy(const QVariantMap &plan) {
    const auto mode = plan.value("mode").toString();
    QStringList args{"dbd", "--boot", mode, "--json"};
    if (mode == "once" || mode == "persistent") {
      args << "--accept-risk";
      if (plan.value("dbd_only").toBool())
        args << "--dbd-only";
    }
    auto *process = new QProcess(this);
    connect(process, &QProcess::errorOccurred, this,
            [this, process](QProcess::ProcessError error) {
              if (error == QProcess::FailedToStart) {
                process->deleteLater();
                emit reply("DbdBoot", {}, process->errorString());
              }
            });
    connect(process, &QProcess::finished, this,
            [this, process](int code, QProcess::ExitStatus exit) {
              process->deleteLater();
              const auto data = QJsonDocument::fromJson(process->readAllStandardOutput())
                                    .toVariant().toMap();
              if (exit == QProcess::NormalExit && !code && data.contains("mode"))
                emit reply("DbdBoot", data, {});
              else {
                auto error = QString::fromUtf8(process->readAllStandardError())
                                 .trimmed().section('\n', -1).left(280);
                emit reply("DbdBoot", {}, error.isEmpty() ? process->errorString() : error);
              }
            });
    process->start(monitor.program(), args);
  }

  void reboot() {
    auto call = QDBusMessage::createMethodCall("org.freedesktop.login1",
        "/org/freedesktop/login1", "org.freedesktop.login1.Manager", "Reboot");
    call.setInteractiveAuthorizationAllowed(true);
    call << true;
    auto watcher = new QDBusPendingCallWatcher(
        QDBusConnection::systemBus().asyncCall(call, 120000), this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this,
            [this](auto *watcher) {
              watcher->deleteLater();
              emit reply("DbdReboot", {}, watcher->error().message());
            });
  }
  static QString packageTarget() {
    const auto id = QSysInfo::productType();
    const auto version = QSysInfo::productVersion();
    if (id == "arch" || QFileInfo::exists("/etc/arch-release"))
      return "arch";
    if (id == "debian" && version.section('.', 0, 0) == "13")
      return "deb13";
    if (id == "ubuntu" && version == "26.04")
      return "ubuntu26.04";
    if (id == "fedora" && version == "44")
      return "fc44";
    return {};
  }
  const QString target = packageTarget();

  QVariantMap setupInfo() const {
    return {{"target", target}, {"pkgrel", DELL_PKGREL},
            {"cpu", QSysInfo::buildCpuArchitecture()},
            {"loaded", QFileInfo::exists("/sys/module/dell_fan")},
            {"unit", QFileInfo::exists("/usr/lib/systemd/system/dell-control.service") ||
                     QFileInfo::exists("/etc/systemd/system/dell-control.service") ||
                     QFileInfo::exists("/lib/systemd/system/dell-control.service")}};
  }

public:
  void start() override {
    connect(&monitor, &QProcess::readyReadStandardOutput, this, [this] {
      while (monitor.canReadLine()) {
        auto data =
            QJsonDocument::fromJson(monitor.readLine()).toVariant().toMap();
        if (!data.isEmpty()) {
          data["linux_setup"] = setupInfo();
          emit sample(data);
        }
      }
    });
    connect(&monitor, &QProcess::errorOccurred, this,
            [this] { emit disconnected(monitor.errorString()); });
    connect(&monitor, &QProcess::finished, this, [this] {
      emit disconnected("Sensor monitor stopped. Restart the application.");
    });
    const auto path = QCoreApplication::applicationDirPath();
    QString cli = path + "/dell-control";
    if (!QFileInfo::exists(cli))
      cli = path + "/../dell-control";
    monitor.start(cli, {"status", "--watch", "2", "--json"});
  }
  ~LinuxTransport() override {
    monitor.disconnect(this);
    monitor.terminate();
    if (!monitor.waitForFinished(1000))
      monitor.kill();
  }
  void send(const QString &method, const QVariantMap &plan) override {
    if (method == "DbdBoot")
      return bootPolicy(plan);
    if (method == "DbdReboot")
      return reboot();
    const QString name = "org.dellcontrol.Fans";
    auto call = QDBusMessage::createMethodCall(name, "/org/dellcontrol/Fans",
                                               name, method);
    if (method == "DellSettings")
      call << plan["key"].toString() << plan["value"].toString() << plan["expected"].toString();
    if (method == "Charge")
      call << plan["start"].toInt() << plan["stop"].toInt();
    if (method == "Profile")
      call << plan["mode"].toString();
    if (method == "Start" || method == "Apply")
      call << QString::fromUtf8(
          QJsonDocument::fromVariant(plan).toJson(QJsonDocument::Compact));
    auto watcher = new QDBusPendingCallWatcher(
        QDBusConnection::systemBus().asyncCall(
            call, method == "State" ? 10000 : 120000),
        this);
    connect(
        watcher, &QDBusPendingCallWatcher::finished, this,
        [this, method](auto *watcher) {
          QDBusPendingReply<QString> result = *watcher;
          watcher->deleteLater();
          if (result.isError())
            emit reply(
                method, {},
                result.error().message().trimmed().section('\n', -1).left(240));
          else
            emit reply(method,
                       QJsonDocument::fromJson(result.value().toUtf8())
                           .toVariant()
                           .toMap(),
                       {});
        });
  }
};
Transport *Transport::create(QObject *parent) {
  auto transport = new LinuxTransport;
  transport->setParent(parent);
  return transport;
}
