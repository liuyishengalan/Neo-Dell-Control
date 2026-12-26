#include "update.h"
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
  updater.offer(package);
  payload[0] = 'X';
  CHECK(!waitUntilDone(updater) && updater.info()["phase"] == "invalid");
  payload.chop(1);
  CHECK(!waitUntilDone(updater));
  payload = bytes + "!";
  CHECK(!waitUntilDone(updater));
  return 0;
}
