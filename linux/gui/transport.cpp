#include "transport.h"
#include <QCoreApplication>
#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QFileInfo>
#include <QJsonDocument>
#include <QProcess>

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

public:
  void start() override {
    connect(&monitor, &QProcess::readyReadStandardOutput, this, [this] {
      while (monitor.canReadLine()) {
        auto data =
            QJsonDocument::fromJson(monitor.readLine()).toVariant().toMap();
        if (!data.isEmpty())
          emit sample(data);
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
    const QString name = "org.dellcontrol.Fans";
    auto call = QDBusMessage::createMethodCall(name, "/org/dellcontrol/Fans",
                                               name, method);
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
