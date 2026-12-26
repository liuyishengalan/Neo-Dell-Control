#pragma once

#include <QHash>
#include <QNetworkAccessManager>
#include <QVariantMap>

namespace DellCatalog {
constexpr int maxCab = 16 * 1024 * 1024;
constexpr int maxXml = 64 * 1024 * 1024;

struct System {
  QString sku, bios, arch;
  int windowsBuild = 0;
  // The inventory stays in the local comparison worker. Never include any
  // instance paths or the Service Tag in requests, logs or the results.
  QHash<QString, QString> drivers;
  QString packageSource;
  QVariantList packages;
};

struct Manifest {
  QString id, path;
  QByteArray digest;
  int size = 0;
};

System identify();
void inventory(System &system);
#ifdef Q_OS_LINUX
QVariantList driverPackages(const QString &program, const QByteArray &output);
#endif
QByteArray unpack(const QByteArray &cab);
Manifest lookup(const QByteArray &xml, const QString &sku);
QVariantMap compare(const QByteArray &xml, const QString &id, const System &system);

class Scanner final : public QObject {
  Q_OBJECT
public:
  void start();
signals:
  void finished(QVariantMap result);
private:
  QNetworkAccessManager *network = nullptr;
  System machine;
  bool scanning = false;
  void fetch(Manifest manifest);
  void complete(QVariantMap result);
};
} // namespace DellCatalog
