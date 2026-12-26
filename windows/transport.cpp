#include "transport.h"
#include <QAbstractNativeEventFilter>
#include <QCoreApplication>
#include <QJsonDocument>
#include <QLocalServer>
#include <QLocalSocket>
#include <QProcess>
#include <QQueue>
#include <QTimer>
#include <QtCore/qt_windows.h>

bool Transport::usesWebView2() { return true; }

bool Transport::claimWindow(QObject *window) {
  // Setup and Uninstall wait for a normal tray exit, including BIOS handoff.
  const HANDLE running = CreateMutexW(nullptr, FALSE, L"Global\\DellControlQt.Running");
  if (running)
    QObject::connect(window, &QObject::destroyed, [running] { CloseHandle(running); });
  auto server = new QLocalServer(window);
  server->setSocketOptions(QLocalServer::UserAccessOption);
  const QString name = "DellControlQt-" + qEnvironmentVariable("USERNAME");
  QLocalSocket existing;
  existing.connectToServer(name);
  if (existing.waitForConnected(300)) {
    // A scheduled login must never foreground a manually started instance.
    if (!QCoreApplication::arguments().contains("--tray")) {
      existing.write("show");
      existing.waitForBytesWritten(500);
    }
    return false;
  }
  if (!server->listen(name))
    return false;
  QObject::connect(server, &QLocalServer::newConnection, window,
                   [window, server] {
                     while (auto socket = server->nextPendingConnection()) {
                       auto activate = [window, socket] {
                         if (socket->read(4) == "show")
                           QMetaObject::invokeMethod(window, "Show");
                         socket->deleteLater();
                       };
                       if (socket->bytesAvailable())
                         activate();
                       else {
                         QObject::connect(socket, &QLocalSocket::readyRead, window, activate);
                         QTimer::singleShot(1000, socket, &QObject::deleteLater);
                       }
                     }
                   });
  return true;
}

// Only inherited pipes carry hardware commands. The single-instance socket
// above can request window activation only.
class WindowsTransport final : public Transport, public QAbstractNativeEventFilter {
  QProcess worker;
  QQueue<QString> requests;
  QTimer timeout, retry, watchdog;
  bool failed = false, mayControl = false, stoppingForSleep = false;
  int delay = 2000;
  quint64 lastTick = 0, lastResume = 0;

  void launch() {
    failed = false;
    // A new monitor cannot confirm that a previous guard restored the BIOS.
    // Keep writes locked until an explicit Auto request succeeds.
    QStringList args;
    if (mayControl)
      args << "--recovery";
    worker.start(QCoreApplication::applicationDirPath() +
                     "/DellControlBridge.exe", args);
  }
  void fail() {
    if (failed)
      return;
    failed = true;
    stoppingForSleep = false;
    timeout.stop();
    worker.closeWriteChannel();
    retry.start(delay);
    delay = qMin(30000, delay * 2);
    emit disconnected("SensorTimeout");
    // Never replay commands on a replacement bridge.
    while (!requests.isEmpty())
      emit reply(requests.dequeue(), {}, "SensorTimeout");
  }

  void powerChange(bool resume) {
    const auto now = GetTickCount64();
    if (resume) {
      lastTick = now;
      if (lastResume && now - lastResume < 3000)
        return;
      lastResume = now;
      delay = 2000;
      if (failed) {
        retry.start(delay);
        return;
      }
    } else {
      lastResume = 0;
    }
    if (failed || stoppingForSleep)
      return;
    // Send Stop before suspend when possible. Wait for the guard's final
    // acknowledgement, including when Start was still in flight.
    if (mayControl) {
      stoppingForSleep = true;
      if (!requests.contains("Stop"))
        enqueue("Stop", {});
    } else if (resume) {
      // Reopen WMI, GPU and energy counter handles after sleep.
      fail();
    }
  }

  bool nativeEventFilter(const QByteArray &type, void *message, qintptr *) override {
    if (type == "windows_generic_MSG") {
      const auto msg = static_cast<MSG *>(message);
      if (msg->message == WM_POWERBROADCAST) {
        if (msg->wParam == PBT_APMSUSPEND)
          powerChange(false);
        else if (msg->wParam == PBT_APMRESUMEAUTOMATIC ||
                 msg->wParam == PBT_APMRESUMESUSPEND)
          powerChange(true);
      }
    }
    return false;
  }

public:
  void start() override {
    QCoreApplication::instance()->installNativeEventFilter(this);
    // Fall back to elapsed uptime when Modern Standby skips a broadcast.
    lastTick = GetTickCount64();
    connect(&watchdog, &QTimer::timeout, this, [this] {
      const auto now = GetTickCount64();
      if (now - lastTick > 12000)
        powerChange(true);
      lastTick = now;
    });
    watchdog.start(2000);
    retry.setSingleShot(true);
    connect(&retry, &QTimer::timeout, this, [this] {
      if (worker.state() == QProcess::NotRunning) {
        launch();
      } else {
        // Only retire the bridge, never the separate BIOS recovery guard.
        worker.kill();
        retry.start(500);
      }
    });
    timeout.setSingleShot(true);
    timeout.setInterval(15000);
    connect(&timeout, &QTimer::timeout, this, &WindowsTransport::fail);
    connect(&worker, &QProcess::readyReadStandardOutput, this, [this] {
      while (worker.canReadLine() && !failed) {
        auto response =
            QJsonDocument::fromJson(worker.readLine()).toVariant().toMap();
        if (requests.isEmpty() || response.value("method") != requests.head()) {
          fail();
          return;
        }
        auto method = requests.dequeue();
        if (requests.isEmpty())
          timeout.stop();
        else
          timeout.start();
        auto data = response.value("sample").toMap();
        const auto result = response.value("result").toMap();
        if (result.contains("active") && result.contains("restore_failed"))
          mayControl = result.value("active").toBool() ||
                       result.value("restore_failed").toBool() ||
                       requests.contains("Start") || requests.contains("Auto");
        if (!data.isEmpty()) {
          delay = 2000;
          emit sample(data);
        }
        emit reply(method, result, response.value("error").toString());
        if (stoppingForSleep && method == "Stop")
          fail();
      }
    });
    connect(&worker, &QProcess::errorOccurred, this, &WindowsTransport::fail);
    connect(&worker, &QProcess::finished, this, &WindowsTransport::fail);
    launch();
  }
  void send(const QString &method, const QVariantMap &plan) override {
    if (failed || stoppingForSleep) {
      emit reply(method, {}, "SensorTimeout");
      return;
    }
    enqueue(method, plan);
  }

private:
  void enqueue(const QString &method, const QVariantMap &plan) {
    QVariantMap request{{"method", method}, {"plan", plan}};
    if (requests.isEmpty())
      timeout.start();
    if (method == "Start" || method == "Auto")
      mayControl = true;
    requests.enqueue(method);
    if (worker.write(
            QJsonDocument::fromVariant(request).toJson(QJsonDocument::Compact) +
            '\n') < 0)
      fail();
  }

public:
  ~WindowsTransport() override {
    QCoreApplication::instance()->removeNativeEventFilter(this);
    worker.disconnect(this);
    worker.closeWriteChannel();
    worker.waitForFinished(4000);
  }
};
Transport *Transport::create(QObject *parent) {
  // Wine can stall the threaded animation driver during the initial fade.
  // Select the basic loop before the first Quick window is created.
  if (!qEnvironmentVariableIsSet("QSG_RENDER_LOOP") &&
      GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "wine_get_version"))
    qputenv("QSG_RENDER_LOOP", "basic");
  auto transport = new WindowsTransport;
  transport->setParent(parent);
  return transport;
}
