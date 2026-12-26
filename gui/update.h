#pragma once
#include <QCryptographicHash>
#include <QFile>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QPointer>
#include <QVariantMap>

namespace Updates {
struct Package {
  QString name, target;
  QUrl url;
  QByteArray hash;
  qint64 size = 0;
};

bool validTag(const QString &tag);
Package select(const QJsonObject &release, const QString &target, QString cpu);
bool allowedRedirect(const QUrl &url);
bool handoffConfirmed(const QVariantMap &reply, bool stopping, const QString &error);
QStringList installCommand(const QString &target, const QString &file);

class Updater final : public QObject {
  Q_OBJECT
public:
  explicit Updater(QNetworkAccessManager *manager);
  ~Updater() override;
  QVariantMap info() const;
  void offer(const Package &asset);
  void download();
  void cancel();
  bool ready() const { return phase == "ready" || phase == "installFailed"; }
  bool locked() const { return phase == "installing"; }
  bool downloading() const { return phase == "downloading"; }
  void install();
signals:
  void changed();
  void exiting();
private:
  QNetworkAccessManager *network;
  QPointer<QNetworkReply> reply;
  Package package;
  QFile file;
  QCryptographicHash digest{QCryptographicHash::Sha256};
  QString phase, directory;
  int percent = 0;
  void cleanup();
  void setPhase(const QString &value);
  void fetch(const QUrl &url, int redirects);
  void finishDownload();
  void launchInstaller();
};
} // namespace Updates
