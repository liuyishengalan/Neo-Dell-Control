#include "upgrade.h"
#include "update.h"
#include <QCoreApplication>
#include <QFileInfo>
#include <QJsonDocument>
#include <QSysInfo>
#include <QTimer>
#include <functional>

namespace Updates {
QString nativeVersion(const QString &target, const QString &version, const QString &revision) {
  return version + "-" + revision + (target == "arch" ? QString() : "." + target);
}

QStringList packageQuery(const QString &target) {
  if (target == "deb13" || target == "ubuntu26.04")
    return {"/usr/bin/dpkg-query", "-W", "-f=${Version} ${Status}", "dell-control"};
  if (target == "fc44")
    return {"/usr/bin/rpm", "-q", "--qf", "%{VERSION}-%{RELEASE}", "dell-control"};
  if (target == "arch")
    return {"/usr/bin/pacman", "-Q", "dell-control"};
  return {};
}

InstalledPackage parsePackage(const QString &target, int code, const QByteArray &output) {
  if (code != 0)
    return {{}, false, code == 1};
  const auto text = QString::fromUtf8(output).trimmed();
  if (text.isEmpty() || text.contains('\n'))
    return {};
  if (target == "deb13" || target == "ubuntu26.04") {
    const auto fields = text.split(' ');
    if (fields.size() == 4)
      return {fields[0], fields[2] == "ok" && fields[3] == "installed"};
  } else if (target == "fc44" && !text.contains(' ')) {
    return {text, true};
  } else if (target == "arch" && text.startsWith("dell-control ")) {
    return {text.mid(13), true};
  }
  return {};
}

bool canRestore(const InstalledPackage &before, const InstalledPackage &after,
                const QString &original, const QString &requested, int exitCode) {
  // Never retry authorization after a cancellation, replace an unrelated
  // version, or guess which build was installed before the transaction.
  if (!before.configured || before.version != original || original == requested ||
      exitCode == 126 || exitCode == 127)
    return false;
  return after.missing || (after.version == original && !after.configured) ||
         (after.version == requested && (exitCode != 0 || !after.configured));
}

#ifndef UPDATE_TEST
// All queries and downloads run as the desktop user. Only the distro's package
// manager goes through polkit. Keep the desktop alive until recovery completes.
class Updater::LinuxInstall final : public QObject {
  Updater *owner;
  Updater recovery;
  const QString target, tag, original, requested;
  const QString executable = "/usr/bin/dell-control-gui";
  InstalledPackage before;
  QByteArray originalDigest;

  QByteArray executableDigest() const {
    QFile file(executable);
    QCryptographicHash hash(QCryptographicHash::Sha256);
    if (!file.open(QIODevice::ReadOnly) || !hash.addData(&file))
      return {};
    return hash.result();
  }

  void finish(const QString &phase) {
    deleteLater();
    if (phase.isEmpty())
      emit owner->exiting();
    else
      owner->setPhase(phase);
  }

  void run(QStringList command, bool query, std::function<void(int, QByteArray)> done) {
    if (command.isEmpty())
      return done(-1, {});
    auto *job = new QProcess(this);
    job->setWorkingDirectory("/");
    job->setStandardInputFile(QProcess::nullDevice());
    if (query) {
      auto env = QProcessEnvironment::systemEnvironment();
      env.insert("LC_ALL", "C");
      job->setProcessEnvironment(env);
      QTimer::singleShot(10000, job, [job] {
        if (job->state() != QProcess::NotRunning)
          job->kill();
      });
    } else {
      job->setStandardOutputFile(QProcess::nullDevice());
      job->setStandardErrorFile(QProcess::nullDevice());
      command.prepend("/usr/bin/pkexec");
    }
    connect(job, &QProcess::errorOccurred, this, [job, done](auto error) {
      if (error == QProcess::FailedToStart) {
        job->deleteLater();
        done(-1, {});
      }
    });
    connect(job, &QProcess::finished, this, [job, query, done](int code, auto status) {
      job->deleteLater();
      done(status == QProcess::NormalExit ? code : -1,
           query ? job->readAllStandardOutput() : QByteArray{});
    });
    const auto program = command.takeFirst();
    job->start(program, command);
  }

  void inspect(std::function<void(InstalledPackage)> done) {
    run(packageQuery(target), true, [this, done](int code, const QByteArray &out) {
      auto state = parsePackage(target, code, out);
      // A query failure alone is insufficient evidence that the app was removed.
      if (state.missing && QFileInfo::exists(executable))
        state.missing = false;
      done(state);
    });
  }

  void restore() {
    // Repeat the query after the network operation to avoid overwriting a
    // different package installed manually while the old release downloaded.
    inspect([this](const InstalledPackage &now) {
      if (!canRestore(before, now, original, requested, 1) || !recovery.fileIntact())
        return finish("rollbackFailed");
      run(installCommand(target, recovery.file.fileName(), true), false, [this](int code, auto) {
        inspect([this, code](const InstalledPackage &finalState) {
          const bool restored = code == 0 && finalState.configured && finalState.version == original &&
                                executableDigest() == originalDigest;
          finish(restored ? "rolledBack" : "rollbackFailed");
        });
      });
    });
  }

  void fetchPrevious() {
    owner->setPhase("recovering");
    QNetworkRequest request(QUrl("https://api.github.com/repos/liuyishengalan/Neo-Dell-Control/releases/tags/" + tag));
    request.setRawHeader("User-Agent", "Neo-Dell-Control");
    request.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::SameOriginRedirectPolicy);
    request.setTransferTimeout(12000);
    auto *reply = owner->network->get(request);
    connect(reply, &QNetworkReply::finished, this, [this, reply] {
      reply->deleteLater();
      const auto object = QJsonDocument::fromJson(reply->readAll()).object();
      const auto asset = Updates::select(object, target, QSysInfo::buildCpuArchitecture());
      if (reply->error() || object["tag_name"] != tag || asset.name.isEmpty() ||
          nativeVersion(target, asset.version, asset.revision) != original)
        return finish("rollbackFailed");
      recovery.offer(asset);
      connect(&recovery, &Updater::changed, this, [this] {
        if (recovery.downloading())
          return;
        if (!recovery.ready())
          return finish("rollbackFailed");
        restore();
      });
      recovery.download();
    });
  }

public:
  explicit LinuxInstall(Updater *updater)
      : QObject(updater), owner(updater), recovery(updater->network), target(updater->package.target),
        tag(QCoreApplication::applicationVersion()), original(nativeVersion(target, tag.mid(1), DELL_PKGREL)),
        requested(nativeVersion(target, updater->package.version, updater->package.revision)) {}

  void start() {
    inspect([this](const InstalledPackage &installed) {
      before = installed;
      if (!validTag(tag) || (!before.version.isEmpty() && before.version != original))
        return finish("installFailed");
      originalDigest = executableDigest();
      if (!owner->fileIntact())
        return finish("invalid");
      run(installCommand(target, owner->file.fileName()), false, [this](int code, auto) {
        if (code == 126 || code == 127)
          return finish("installFailed");
        inspect([this, code](const InstalledPackage &after) {
          if (!code && after.configured && after.version == requested && QFileInfo(executable).isExecutable())
            return finish({});
          if (after.configured && after.version == original && executableDigest() == originalDigest)
            return finish("installFailed");
          if (originalDigest.isEmpty() || !canRestore(before, after, original, requested, code))
            return finish("rollbackFailed");
          fetchPrevious();
        });
      });
    });
  }
};

void Updater::launchLinux() {
  (new LinuxInstall(this))->start();
}
#endif
} // namespace Updates
