#include "transport.h"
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
  auto server = new QLocalServer(window);
  server->setSocketOptions(QLocalServer::UserAccessOption);
  const QString name = "DellControlQt-" + qEnvironmentVariable("USERNAME");
  QLocalSocket existing;
  existing.connectToServer(name);
  if (existing.waitForConnected(300))
    return false;
  if (!server->listen(name))
    return false;
  QObject::connect(server, &QLocalServer::newConnection, window,
                   [window, server] {
                     while (auto socket = server->nextPendingConnection()) {
                       socket->deleteLater();
                       QMetaObject::invokeMethod(window, "Show");
                     }
                   });
  return true;
}

// Only inherited pipes carry hardware commands. The single-instance socket
// above can request window activation only.
class WindowsTransport final : public Transport {
  QProcess worker;
  QQueue<QString> requests;
  QTimer timeout;
  bool failed = false;
  void fail(QString error) {
    if (failed)
      return;
    failed = true;
    timeout.stop();
    worker.closeWriteChannel();
    while (!requests.isEmpty())
      emit reply(requests.dequeue(), {}, error);
    emit disconnected(error);
  }

public:
  void start() override {
    timeout.setSingleShot(true);
    timeout.setInterval(15000);
    connect(&timeout, &QTimer::timeout, this, [this] {
      fail("Windows hardware monitor timed out. Restart Dell Control.");
    });
    connect(&worker, &QProcess::readyReadStandardOutput, this, [this] {
      while (worker.canReadLine() && !failed) {
        auto response =
            QJsonDocument::fromJson(worker.readLine()).toVariant().toMap();
        if (requests.isEmpty() || response.value("method") != requests.head()) {
          fail("Unexpected hardware response.");
          return;
        }
        auto method = requests.dequeue();
        if (requests.isEmpty())
          timeout.stop();
        else
          timeout.start();
        auto data = response.value("sample").toMap();
        if (!data.isEmpty())
          emit sample(data);
        emit reply(method, response.value("result").toMap(),
                   response.value("error").toString());
      }
    });
    connect(&worker, &QProcess::errorOccurred, this,
            [this] { fail(worker.errorString()); });
    connect(&worker, &QProcess::finished, this, [this] {
      fail("Windows hardware monitor stopped. Restart Dell Control.");
    });
    worker.start(QCoreApplication::applicationDirPath() +
                     "/DellControlBridge.exe",
                 QStringList{});
  }
  void send(const QString &method, const QVariantMap &plan) override {
    if (failed) {
      emit reply(method, {}, "Windows hardware monitor unavailable.");
      return;
    }
    QVariantMap request{{"method", method}, {"plan", plan}};
    if (requests.isEmpty())
      timeout.start();
    requests.enqueue(method);
    if (worker.write(
            QJsonDocument::fromVariant(request).toJson(QJsonDocument::Compact) +
            '\n') < 0)
      fail(worker.errorString());
  }
  ~WindowsTransport() override {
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
