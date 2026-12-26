#include "update.h"
#include <QCoreApplication>
#include <QDir>
#include <QJsonArray>
#include <QProcess>
#include <QRegularExpression>
#include <QTemporaryDir>
#ifdef Q_OS_WIN
#include <QtCore/qt_windows.h>
#include <shlobj.h>
#include <QUuid>
#endif

namespace Updates {
#ifdef Q_OS_WIN
static QString programFiles() {
  PWSTR path = nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_ProgramFilesX64, 0, nullptr, &path)))
    return {};
  const auto result = QDir::fromNativeSeparators(QString::fromWCharArray(path));
  CoTaskMemFree(path);
  return result;
}
#endif
bool validTag(const QString &tag) {
  static const QRegularExpression format(R"(^v[0-9]{1,8}\.[0-9]{1,8}\.[0-9]{1,8}\z)");
  return format.match(tag).hasMatch();
}

Package select(const QJsonObject &release, const QString &target, QString cpu) {
  const auto tag = release["tag_name"].toString();
  if (!validTag(tag) || release["draft"].toBool(true) || release["prerelease"].toBool(true))
    return {};
  if (cpu == "arm64")
    cpu = "aarch64";
  if (cpu != "x86_64" && cpu != "aarch64")
    return {};
  const auto version = QRegularExpression::escape(tag.mid(1));
  const QString revision = "-[1-9][0-9]{0,5}";
  QString pattern = "dell-control-" + version + revision;
  if (target == "windows")
    pattern += "-windows-" + cpu + "[.]msi";
  else if (target == "arch")
    pattern += "-" + cpu + "[.]pkg[.]tar[.]zst";
  else if (target == "fc44")
    pattern += "[.]fc44[.]" + cpu + "[.]rpm";
  else if (target == "deb13" || target == "ubuntu26.04")
    pattern = "dell-control_" + version + revision + "[.]" + QRegularExpression::escape(target)
              + (cpu == "x86_64" ? "_amd64[.]deb" : "_arm64[.]deb");
  else
    return {};

  const QRegularExpression match(QRegularExpression::anchoredPattern(pattern));
  const QRegularExpression sha(R"(^sha256:[0-9a-f]{64}\z)");
  Package result;
  for (const auto &entry : release["assets"].toArray()) {
    const auto asset = entry.toObject();
    const auto name = asset["name"].toString();
    if (!match.match(name).hasMatch())
      continue;
    const QString url = "https://github.com/liuyishengalan/Neo-Dell-Control/releases/download/" + tag + "/" + name;
    const auto digest = asset["digest"].toString();
    const auto size = asset["size"].toInteger();
    if (!result.name.isEmpty() || asset["state"] != "uploaded" ||
        asset["browser_download_url"].toString() != url || !sha.match(digest).hasMatch() ||
        size <= 0 || size > 256 * 1024 * 1024)
      return {};
    result = {name, target, QUrl(url), QByteArray::fromHex(digest.mid(7).toLatin1()), size};
  }
  return result;
}

bool allowedRedirect(const QUrl &url) {
  return url.isValid() && url.scheme() == "https" && url.port(443) == 443 &&
         url.userInfo().isEmpty() && url.host() == "release-assets.githubusercontent.com";
}

bool handoffConfirmed(const QVariantMap &reply, bool stopping, const QString &error) {
  return error.isEmpty() && reply.value("active").typeId() == QMetaType::Bool &&
         !reply.value("active").toBool() && !reply.value("restore_failed").toBool() &&
         (!stopping || !reply.value("error").toBool());
}

Updater::Updater(QNetworkAccessManager *manager) : network(manager) {}
Updater::~Updater() { cleanup(); }

QVariantMap Updater::info() const {
  return {{"phase", phase}, {"name", package.name}, {"size", package.size},
          {"percent", percent}};
}

void Updater::setPhase(const QString &value) {
  phase = value;
  emit changed();
}

void Updater::cleanup() {
  if (reply) {
    reply->disconnect(this);
    reply->abort();
    reply->deleteLater();
    reply.clear();
  }
  if (!directory.isEmpty()) {
    file.close();
    QFile::remove(directory + "/" + package.name);
    QDir().rmdir(directory);
    directory.clear();
  }
  percent = 0;
}

void Updater::offer(const Package &asset) {
  if (downloading() || locked())
    return;
  cleanup();
  package = asset;
  setPhase(package.name.isEmpty() ? "" : "available");
}

void Updater::cancel() {
  if (!downloading())
    return;
  cleanup();
  setPhase("available");
}

void Updater::download() {
  if (downloading() || locked() || ready() || package.name.isEmpty())
    return;
  cleanup();
#if defined(Q_OS_WIN) && !defined(UPDATE_TEST)
  // Inherit Program Files ACLs. Never run an elevated installer from user TEMP.
  const auto base = programFiles();
  const auto path = base + "/DellControl-" + QUuid::createUuid().toString(QUuid::Id128);
  if (base.isEmpty() || !CreateDirectoryW(qUtf16Printable(QDir::toNativeSeparators(path)), nullptr))
    return setPhase("failed");
  directory = path;
#else
#ifdef Q_OS_WIN
  QTemporaryDir temp;
#else
  // pkexec and the package manager need the same filesystem view.
  QTemporaryDir temp("/var/tmp/dell-control-XXXXXX");
#endif
  if (!temp.isValid())
    return setPhase("failed");
  temp.setAutoRemove(false);
  directory = temp.path();
#endif
  file.setFileName(directory + "/" + package.name);
  if (!file.open(QIODevice::WriteOnly | QIODevice::NewOnly)) {
    cleanup();
    return setPhase("failed");
  }
  digest.reset();
  setPhase("downloading");
  fetch(package.url, 0);
}

void Updater::fetch(const QUrl &url, int redirects) {
  QNetworkRequest request(url);
  request.setRawHeader("User-Agent", "Neo-Dell-Control");
  request.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::ManualRedirectPolicy);
  request.setTransferTimeout(30000);
  auto *current = network->get(request);
  reply = current;
  current->setReadBufferSize(256 * 1024);
  auto drain = [this, current] {
    const auto bytes = current->readAll();
    if (current->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt() != 200)
      return true;
    if (bytes.size() > package.size - file.pos() || file.write(bytes) != bytes.size())
      return false;
    digest.addData(bytes);
    const int progress = int(100 * file.pos() / package.size);
    if (progress != percent) {
      percent = progress;
      emit changed();
    }
    return true;
  };
  connect(current, &QIODevice::readyRead, this, [this, drain] {
    if (!drain()) {
      cleanup();
      setPhase("failed");
    }
  });
  connect(current, &QNetworkReply::finished, this, [this, current, redirects, drain] {
    reply.clear();
    current->deleteLater();
    const auto next = current->attribute(QNetworkRequest::RedirectionTargetAttribute).toUrl();
    if (!current->error() && !next.isEmpty() && redirects < 2 && file.pos() == 0 && allowedRedirect(next))
      return fetch(next, redirects + 1);
    if (current->error() || current->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt() != 200 ||
        !drain() || !file.flush()) {
      cleanup();
      return setPhase("failed");
    }
    finishDownload();
  });
}

void Updater::finishDownload() {
  file.close();
  if (file.size() != package.size || digest.result() != package.hash) {
    cleanup();
    return setPhase("invalid");
  }
  setPhase("ready");
}

void Updater::install() {
  if (!ready())
    return;
  // Recheck the on-disk bytes after the confirmation dialog.
  digest.reset();
  if (!file.open(QIODevice::ReadOnly) || file.size() != package.size ||
      !digest.addData(&file) || digest.result() != package.hash) {
    cleanup();
    return setPhase("invalid");
  }
  file.close();
  setPhase("installing");
  launchInstaller();
}

QStringList installCommand(const QString &target, const QString &file) {
  if (target == "deb13" || target == "ubuntu26.04")
    return {"/usr/bin/apt-get", "-y", "--no-remove", "install", file};
  if (target == "fc44")
    return {"/usr/bin/dnf", "-y", "install", file};
  if (target == "arch")
    return {"/usr/bin/pacman", "-U", "--noconfirm", file};
  return {};
}

void Updater::launchInstaller() {
#ifdef UPDATE_TEST
  // Test binaries never launch system installers.
  setPhase("installFailed");
#elif defined(Q_OS_WIN)
  wchar_t system[MAX_PATH];
  const auto length = GetSystemDirectoryW(system, MAX_PATH);
  QFile script(":/upgrade.ps1");
  if (!length || length >= MAX_PATH || !script.open(QIODevice::ReadOnly))
    return setPhase("installFailed");
  const auto systemDir = QString::fromWCharArray(system);
  QProcess job;
  auto env = QProcessEnvironment::systemEnvironment();
  env.insert("DELL_MSI", QDir::toNativeSeparators(file.fileName()));
  env.insert("DELL_SHA256", QString::fromLatin1(package.hash.toHex()));
  env.insert("DELL_PID", QString::number(QCoreApplication::applicationPid()));
  env.insert("DELL_EXE", QDir::toNativeSeparators(programFiles() + "/Dell Control/Dell Control.exe"));
  env.insert("PSModulePath", systemDir + "\\WindowsPowerShell\\v1.0\\Modules");
  job.setProcessEnvironment(env);
  job.setWorkingDirectory(systemDir);
  job.setProgram(systemDir + "/WindowsPowerShell/v1.0/powershell.exe");
  job.setArguments({"-WindowStyle", "Hidden", "-NoProfile", "-NonInteractive",
                    "-Command", QString::fromUtf8(script.readAll())});
  if (!job.startDetached())
    return setPhase("installFailed");
  directory.clear(); // The waiting process owns cleanup after this point.
  emit exiting();
  QCoreApplication::quit();
#else
  auto args = installCommand(package.target, file.fileName());
  if (args.isEmpty())
    return setPhase("installFailed");
  auto *job = new QProcess(this);
  job->setWorkingDirectory("/");
  job->setStandardInputFile(QProcess::nullDevice());
  connect(job, &QProcess::errorOccurred, this, [this, job](auto error) {
    if (error == QProcess::FailedToStart) {
      job->deleteLater();
      setPhase("installFailed");
    }
  });
  connect(job, &QProcess::finished, this, [this, job](int code, auto status) {
    job->deleteLater();
    if (code || status != QProcess::NormalExit)
      return setPhase("installFailed");
    emit exiting();
  });
  job->start("/usr/bin/pkexec", args);
#endif
}
} // namespace Updates
