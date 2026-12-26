#pragma once
#include <QCryptographicHash>
#include <QFile>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QPointer>
#include <QProcess>
#include <QVariantMap>

namespace Updates {
struct Package {
  QString name, target;
  QUrl url;
  QByteArray hash;
  qint64 size = 0;
  QString version, revision;
};

bool validTag(const QString &tag);
QString notes(const QString &body);
bool shouldNotify(const QString &tag, const QString &skipped, const QString &notified);
QString windowsTarget(bool portable, bool installed);
Package select(const QJsonObject &release, const QString &target, QString cpu);
bool allowedRedirect(const QUrl &url);
bool handoffConfirmed(const QVariantMap &reply, bool stopping, const QString &error);
QStringList installCommand(const QString &target, const QString &file, bool restore = false);

class Updater final : public QObject {
  Q_OBJECT
public:
  explicit Updater(QNetworkAccessManager *manager);
  ~Updater() override;
  QVariantMap info() const;
  void offer(const Package &asset);
  void download();
  void cancel();
  void discard();
#ifdef UPDATE_TEST
  QString downloadPath() const { return file.fileName(); }
#endif
#if defined(Q_OS_WIN) && defined(UPDATE_TEST)
  bool verifyLocal(const QString &archive, const QString &executable);
#endif
  bool ready() const { return phase == "ready" || phase == "installFailed"; }
  bool locked() const { return phase == "installing" || phase == "recovering"; }
  bool verifying() const { return phase == "verifying"; }
  bool downloading() const { return phase == "downloading"; }
  void install(const QVariantMap &strings = {});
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
  QString signature, publisher, signer;
  QVariantMap messages;
#ifdef Q_OS_WIN
  bool prepareHelper(QProcess &helper, bool verifyOnly);
  void verifyWindows();
#elif defined(Q_OS_LINUX)
  class LinuxInstall;
  void launchLinux();
#endif
  int percent = 0;
  void cleanup();
  void setPhase(const QString &value);
  void fetch(const QUrl &url, int redirects);
  void finishDownload();
  bool fileIntact() const;
  void launchInstaller();
};
} // namespace Updates
