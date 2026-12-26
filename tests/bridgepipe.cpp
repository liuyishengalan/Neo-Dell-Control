#include <QCoreApplication>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QTimer>

// Python subprocess uses different pipe handles on Windows. Exercise the
// desktop's asynchronous QProcess path, sending each frame after a reply.
int main(int argc, char **argv) {
  QCoreApplication app(argc, argv);
  if (argc != 2 || QFileInfo(app.arguments().at(1)).fileName() != "BridgeTest.exe")
    return 1;
  QProcess bridge;
  QStringList methods{"State", "Probe", "State", "ServiceTag", "State", "Probe",
                      "DellSettings", "State", "State"};
  bool awaitingSettings = false;
  auto send = [&] {
    QJsonObject request{{"method", methods.first()}, {"plan", QJsonObject{}}};
    bridge.write(QJsonDocument(request).toJson(QJsonDocument::Compact) + '\n');
  };
  QObject::connect(&bridge, &QProcess::readyReadStandardOutput, [&] {
    if (!bridge.canReadLine())
      return;
    const auto frame = QJsonDocument::fromJson(bridge.readLine()).object();
    if (methods.isEmpty() || frame["method"] != methods.first() ||
        frame.contains("error") || !frame["result"].isObject() ||
        (methods.first() == "ServiceTag" &&
         frame["result"].toObject()["tag"] != "ABC1234") ||
        (methods.first() == "Probe" &&
         frame["sample"].toObject()["bios"] != "Test")) {
      app.exit(2);
      return;
    }
    const auto result = frame["result"].toObject();
    if (methods.first() == "DellSettings") {
      if (result["status"] != "pending") {
        app.exit(5);
        return;
      }
      awaitingSettings = true;
    } else if (awaitingSettings) {
      if (!result.contains("dell_settings")) {
        QTimer::singleShot(50, &app, send);
        return;
      }
      const auto options = result["dell_settings"].toObject();
      const auto items = options["items"].toObject();
      if (options["status"] != "ready" || items["graphics"].toObject()["current"] != "Enabled" ||
          items["direct"].toObject()["current"] != "Enabled") {
        app.exit(6);
        return;
      }
      awaitingSettings = false;
    } else if (result.contains("dell_settings")) {
      app.exit(7);
      return;
    }
    methods.removeFirst();
    if (methods.isEmpty())
      bridge.closeWriteChannel();
    else
      QTimer::singleShot(50, &app, send);
  });
  QObject::connect(&bridge, &QProcess::finished, [&](int code, QProcess::ExitStatus status) {
    app.exit(methods.isEmpty() && code == 0 && status == QProcess::NormalExit ? 0 : 3);
  });
  QTimer::singleShot(10000, &app, [&] {
    qWarning() << "Bridge stalled at" << methods.value(0, "EOF");
    app.exit(4);
  });
  bridge.start(app.arguments().at(1), QStringList{});
  send();
  return app.exec();
}
