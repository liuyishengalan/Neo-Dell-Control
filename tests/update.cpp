#include "update.h"
#ifdef Q_OS_LINUX
#include "upgrade.h"
#endif
#include <QCoreApplication>
#include <QJsonArray>
#include <QJsonDocument>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTimer>

#define CHECK(expr) do { if (!(expr)) { qCritical() << __LINE__ << #expr; return 1; } } while (0)

using namespace Updates;

static QJsonObject releaseFor(const QString &name, const QByteArray &bytes) {
  const auto hash = QCryptographicHash::hash(bytes, QCryptographicHash::Sha256).toHex();
  QJsonObject asset{{"name", name}, {"state", "uploaded"}, {"size", bytes.size()},
                    {"digest", "sha256:" + QString::fromLatin1(hash)},
                    {"browser_download_url", "https://github.com/liuyishengalan/Neo-Dell-Control/releases/download/v2.0.0/" + name}};
  return {{"tag_name", "v2.0.0"}, {"draft", false}, {"prerelease", false}, {"assets", QJsonArray{asset}}};
}

static bool waitUntilDone(Updater &updater) {
  QEventLoop loop;
  QObject::connect(&updater, &Updater::changed, &loop, [&] {
    if (!updater.downloading())
      loop.quit();
  });
  QTimer::singleShot(60000, &loop, &QEventLoop::quit);
  updater.download();
  if (updater.downloading())
    loop.exec();
  return updater.ready();
}

int main(int argc, char **argv) {
  QCoreApplication app(argc, argv);
  QNetworkAccessManager manager;
  Updater updater(&manager);
  const auto args = app.arguments();
#ifdef Q_OS_WIN
  if (args.size() == 4 && args.at(1) == "--verify") {
    CHECK(updater.verifyLocal(args.at(2), args.at(3)));
    return 0;
  }
#endif
  // Opt-in release smoke test. The updater in this executable has no installer.
  if (args.size() == 3) {
    QFile metadata(args.at(1));
    CHECK(metadata.open(QIODevice::ReadOnly));
    const auto asset = Updates::select(QJsonDocument::fromJson(metadata.readAll()).object(), args.at(2), "x86_64");
    CHECK(!asset.name.isEmpty());
    updater.offer(asset);
    CHECK(waitUntilDone(updater));
    qInfo() << asset.name << asset.size << asset.hash.toHex();
    return 0;
  }
  const QByteArray bytes("release test");
  const QString name = "dell-control-2.0.0-1-windows-x86_64.msi";
  auto release = releaseFor(name, bytes);
  auto package = Updates::select(release, "windows", "x86_64");
  CHECK(package.name == name);
  CHECK(notes("## Fixes\r\n- **New** [features](https://example.org/)") ==
        QStringLiteral("Fixes\n\u2022 New features"));
  CHECK(notes(QString(70000, 'a')).size() == 65536);
  CHECK(notes(" \n\t").isEmpty());
  CHECK(!shouldNotify("v1.4.0", "v1.4.0", {}));
  CHECK(!shouldNotify("v1.4.0", {}, "v1.4.0"));
  CHECK(shouldNotify("v1.4.1", "v1.4.0", "v1.4.0"));
  CHECK(shouldNotify("v1.4.0", {}, {}));
  CHECK(!shouldNotify("draft", {}, {}));
  CHECK(windowsTarget(false, false).isEmpty() && windowsTarget(true, true).isEmpty());
  CHECK(windowsTarget(true, false) == "portable" && windowsTarget(false, true) == "windows");
  CHECK(Updates::select(release, "portable", "x86_64").name.isEmpty());
  for (const auto cpu : {QString("x86_64"), QString("aarch64")}) {
    const auto zip = releaseFor("dell-control-2.0.0-1-windows-" + cpu + ".zip", bytes);
    CHECK(Updates::select(zip, "portable", cpu).size > 0);
    CHECK(Updates::select(zip, "windows", cpu).size == 0);
    CHECK(Updates::select(zip, "portable", cpu == "x86_64" ? "arm64" : "x86_64").size == 0);
  }
  CHECK(Updates::select(release, "windows", "arm64").name.isEmpty());
  CHECK(Updates::select(release, "windows", "i386").name.isEmpty());
  CHECK(Updates::select(release, "fc44", "x86_64").name.isEmpty());
  CHECK(Updates::select(releaseFor("dell-control_2.0.0-2.deb13_arm64.deb", bytes), "deb13", "arm64").size > 0);
  CHECK(Updates::select(releaseFor("dell-control_2.0.0-1.ubuntu26.04_amd64.deb", bytes), "ubuntu26.04", "x86_64").size > 0);
  CHECK(Updates::select(releaseFor("dell-control-2.0.0-1.fc44.aarch64.rpm", bytes), "fc44", "aarch64").size > 0);
  CHECK(Updates::select(releaseFor("dell-control-2.0.0-1-x86_64.pkg.tar.zst", bytes), "arch", "x86_64").size > 0);
  CHECK(Updates::select(releaseFor("dell-control-dkms-2.0.0-1-x86_64.pkg.tar.zst", bytes), "arch", "x86_64").size == 0);
  CHECK(installCommand("deb13", "/var/tmp/test.deb").first() == "/usr/bin/apt-get");
  CHECK(installCommand("unknown", "file").isEmpty());
  CHECK(!installCommand("deb13", "file").contains("--allow-downgrades"));
  CHECK(installCommand("deb13", "file", true).contains("--allow-downgrades"));
  CHECK(installCommand("ubuntu26.04", "file", true).contains("--no-remove"));
  CHECK(installCommand("fc44", "file", true).last() == "file");
  CHECK(installCommand("arch", "file", true).contains("-U"));
#ifdef Q_OS_LINUX
  CHECK(packageQuery("unsupported").isEmpty());
  CHECK(nativeVersion("deb13", "1.3.1", "2") == "1.3.1-2.deb13");
  CHECK(nativeVersion("arch", "1.3.1", "1") == "1.3.1-1");
  CHECK(nativeVersion("fc44", "1.3.1", "1") == "1.3.1-1.fc44");
  CHECK(parsePackage("arch", 0, "dell-control 1.3.1-1\n").version == "1.3.1-1");
  CHECK(parsePackage("fc44", 0, "1.3.1-1.fc44\n").configured);
  const QString old = "1.3.1-1.deb13", next = "2.0.0-1.deb13";
  const auto before = parsePackage("deb13", 0, "1.3.1-1.deb13 install ok installed");
  const auto partial = parsePackage("deb13", 0, "2.0.0-1.deb13 install ok unpacked");
  CHECK(before.configured && !partial.configured);
  CHECK(canRestore(before, partial, old, next, 100));
  CHECK(canRestore(before, {next, true}, old, next, 1));
  CHECK(canRestore(before, {old, false}, old, next, 1));
  CHECK(canRestore(before, parsePackage("deb13", 1, {}), old, next, 1));
  CHECK(!canRestore(before, {}, old, next, 1));
  CHECK(!canRestore(before, before, old, next, 1));
  CHECK(!canRestore(before, {"2.0.1-1.deb13", true}, old, next, 1));
  CHECK(!canRestore(before, partial, old, next, 126));
  CHECK(!canRestore(before, partial, old, next, 127));
  CHECK(!canRestore(before, {next, true}, old, next, 0));
  CHECK(!canRestore({}, partial, old, next, 1));
#endif
  auto asset = release["assets"].toArray().first().toObject();
  release["assets"] = QJsonArray{asset, asset};
  CHECK(Updates::select(release, "windows", "x86_64").size == 0);
  for (auto field : {"digest", "size", "state", "browser_download_url"}) {
    auto bad = asset;
    bad.remove(field);
    release["assets"] = QJsonArray{bad};
    CHECK(Updates::select(release, "windows", "x86_64").size == 0);
  }
  CHECK(!validTag("v1.2.3\n") && !validTag("1.2.3") && !validTag("v1.2.3-rc"));
  CHECK(allowedRedirect(QUrl("https://release-assets.githubusercontent.com/path")));
  CHECK(!allowedRedirect(QUrl("https://release-assets.githubusercontent.com.example.org/path")));
  CHECK(!allowedRedirect(QUrl("http://release-assets.githubusercontent.com/path")));
  CHECK(handoffConfirmed({{"active", false}}, true, {}));
  CHECK(!handoffConfirmed({}, false, {}));
  CHECK(!handoffConfirmed({{"active", true}}, true, {}));
  CHECK(!handoffConfirmed({{"active", false}}, false, "timeout"));
  CHECK(!handoffConfirmed({{"active", false}, {"restore_failed", true}}, false, {}));
  CHECK(!handoffConfirmed({{"active", false}, {"error", true}}, true, {}));

  QTcpServer server;
  CHECK(server.listen(QHostAddress::LocalHost));
  QByteArray payload = bytes;
  QObject::connect(&server, &QTcpServer::newConnection, &server, [&] {
    auto socket = server.nextPendingConnection();
    QObject::connect(socket, &QTcpSocket::readyRead, socket, [&, socket] {
      socket->readAll();
      socket->write("HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: " +
                    QByteArray::number(payload.size()) + "\r\n\r\n" + payload);
      socket->disconnectFromHost();
    });
  });
  package.url = QUrl("http://127.0.0.1:" + QString::number(server.serverPort()) + "/sample");
  updater.offer(package);
  updater.download();
  updater.cancel();
  CHECK(updater.info()["phase"] == "available");
  CHECK(waitUntilDone(updater));
  CHECK(updater.info()["percent"] == 100);
  updater.install();
  CHECK(updater.info()["phase"] == "installFailed"); // Stub installer
  updater.discard();
  CHECK(updater.info()["phase"] == "available" && !updater.ready());
  CHECK(waitUntilDone(updater));
  QFile tampered(updater.downloadPath());
  CHECK(tampered.open(QIODevice::WriteOnly | QIODevice::Truncate));
  CHECK(tampered.write(QByteArray(bytes.size(), 'x')) == bytes.size());
  tampered.close();
  updater.install();
  CHECK(updater.info()["phase"] == "invalid" && !tampered.exists());
  updater.offer(package);
  payload[0] = 'X';
  CHECK(!waitUntilDone(updater) && updater.info()["phase"] == "invalid");
  payload.chop(1);
  CHECK(!waitUntilDone(updater));
  payload = bytes + "!";
  CHECK(!waitUntilDone(updater));
  return 0;
}
