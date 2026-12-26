#include "update.h"
#include <QCoreApplication>
#include <QDir>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QProcess>
#include <QRegularExpression>
#include <QTemporaryDir>
#include <QTimer>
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

QString notes(const QString &body) {
  // Present common GitHub formatting as plain text. Never load embedded HTML,
  // remote images or arbitrary link destinations from a release description.
  auto text = body.left(65536).replace("\r\n", "\n").replace('\r', '\n');
  text.remove(QRegularExpression(R"((?m)^#{1,6}[ \t]+)"));
  text.replace(QRegularExpression(R"((?m)^[-*][ \t]+)"), QString(QChar(0x2022)) + " ");
  text.replace(QRegularExpression(R"(!?\[([^\]\n]{1,256})\]\(https?://[^)\n]+\))"), "\\1");
  return text.remove("**").remove('`').trimmed();
}

bool shouldNotify(const QString &tag, const QString &skipped, const QString &notified) {
  return validTag(tag) && tag != skipped && tag != notified;
}

QString windowsTarget(bool portable, bool installed) {
  // Never convert an unpacked ZIP to an MSI on an ambiguous installation.
  if (portable == installed)
    return {};
  return portable ? "portable" : "windows";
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
  const QString revision = "-([1-9][0-9]{0,5})";
  QString pattern = "dell-control-" + version + revision;
  if (target == "windows")
    pattern += "-windows-" + cpu + "[.]msi";
  else if (target == "portable")
    pattern += "-windows-" + cpu + "[.]zip";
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
    const auto parsed = match.match(name);
    if (!parsed.hasMatch())
      continue;
    const QString url = "https://github.com/liuyishengalan/Neo-Dell-Control/releases/download/" + tag + "/" + name;
    const auto digest = asset["digest"].toString();
    const auto size = asset["size"].toInteger();
    if (!result.name.isEmpty() || asset["state"] != "uploaded" ||
        asset["browser_download_url"].toString() != url || !sha.match(digest).hasMatch() ||
        size <= 0 || size > 256 * 1024 * 1024)
      return {};
    result = {name, target, QUrl(url), QByteArray::fromHex(digest.mid(7).toLatin1()), size,
              tag.mid(1), parsed.captured(1)};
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
          {"portable", package.target == "portable"}, {"signature", signature},
          {"publisher", publisher},
#if defined(Q_OS_WIN) && !defined(DELL_SIGNING_THUMBPRINT)
          {"unsignedBuild", true},
#endif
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
  signature.clear();
  signer.clear();
  publisher.clear();
}

void Updater::offer(const Package &asset) {
  if (downloading() || locked() || verifying())
    return;
  cleanup();
  package = asset;
  setPhase(package.name.isEmpty() ? "" : "available");
}

void Updater::cancel() {
  if (!downloading())
    return;
  discard();
}

void Updater::discard() {
  if (locked() || verifying() || package.name.isEmpty())
    return;
  cleanup();
  setPhase("available");
}

void Updater::download() {
  if (downloading() || locked() || verifying() || ready() || package.name.isEmpty())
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
#if defined(Q_OS_WIN) && !defined(UPDATE_TEST)
  verifyWindows();
#else
  setPhase("ready");
#endif
}

bool Updater::fileIntact() const {
  QFile local(file.fileName());
  QCryptographicHash hash(QCryptographicHash::Sha256);
  return !QFileInfo(local).isSymLink() && local.open(QIODevice::ReadOnly) &&
         local.size() == package.size && hash.addData(&local) && hash.result() == package.hash;
}

void Updater::install(const QVariantMap &strings) {
  if (!ready())
    return;
  messages = strings;
  // Recheck the on-disk bytes after the confirmation dialog.
  if (!fileIntact()) {
    cleanup();
    return setPhase("invalid");
  }
  setPhase("installing");
  launchInstaller();
}

QStringList installCommand(const QString &target, const QString &file, bool restore) {
  if (target == "deb13" || target == "ubuntu26.04") {
    QStringList args{"/usr/bin/apt-get", "-y", "--no-remove"};
    if (restore)
      args << "--allow-downgrades" << "--reinstall";
    return args << "install" << file;
  }
  if (target == "fc44")
    return {"/usr/bin/dnf", "-y", "install", file};
  if (target == "arch")
    return {"/usr/bin/pacman", "-U", "--noconfirm", file};
  return {};
}

#ifdef Q_OS_WIN
bool Updater::prepareHelper(QProcess &helper, bool verifyOnly) {
  wchar_t system[MAX_PATH];
  const auto length = GetSystemDirectoryW(system, MAX_PATH);
  QFile portable(":/portable.ps1"), script(":/upgrade.ps1");
  if (!length || length >= MAX_PATH || !script.open(QIODevice::ReadOnly) ||
      !portable.open(QIODevice::ReadOnly))
    return false;
  const auto systemDir = QString::fromWCharArray(system);
  auto env = QProcessEnvironment::systemEnvironment();
  env.insert("DELL_PACKAGE", QDir::toNativeSeparators(file.fileName()));
  env.insert("DELL_SHA256", QString::fromLatin1(package.hash.toHex()));
  env.insert("DELL_PID", QString::number(QCoreApplication::applicationPid()));
  env.insert("DELL_EXE", QDir::toNativeSeparators(QCoreApplication::applicationFilePath()));
#ifdef DELL_SIGNING_THUMBPRINT
  env.insert("DELL_SIGNER", DELL_SIGNING_THUMBPRINT);
#else
  env.remove("DELL_SIGNER");
#endif
  if (!verifyOnly) {
    QFile old(QCoreApplication::applicationFilePath());
    QCryptographicHash hash(QCryptographicHash::Sha256);
    if (!old.open(QIODevice::ReadOnly) || !hash.addData(&old))
      return false;
    env.insert("DELL_OLD_HASH", QString::fromLatin1(hash.result().toHex()));
    env.insert("DELL_VERIFIED_SIGNER", signer);
    env.insert("DELL_RESTORED", messages.value("RolledBack").toString());
    env.insert("DELL_FAILED", messages.value("RollbackFailed").toString());
    env.insert("DELL_REBOOT", messages.value("RebootUpdate").toString());
  }
  env.insert("PSModulePath", systemDir + "\\WindowsPowerShell\\v1.0\\Modules");
  helper.setProcessEnvironment(env);
  helper.setWorkingDirectory(systemDir);
  helper.setProgram(systemDir + "/WindowsPowerShell/v1.0/powershell.exe");
  const auto source = QString::fromUtf8(portable.readAll()) + "\n" +
                      QString::fromUtf8(script.readAll()) + "\nInvoke-DellUpgrade" +
                      (verifyOnly ? " -VerifyOnly" : "");
  helper.setArguments({"-WindowStyle", "Hidden", "-NoProfile", "-NonInteractive",
                       "-Command", source});
  return true;
}

#ifdef UPDATE_TEST
// Exercise the same embedded verifier and Windows command-line quoting without
// starting an installer. The verifier works on an isolated copy of the package.
bool Updater::verifyLocal(const QString &archive, const QString &executable) {
  QTemporaryDir temp;
  QFile source(archive);
  QCryptographicHash hash(QCryptographicHash::Sha256);
  file.setFileName(temp.filePath(QFileInfo(archive).fileName()));
  if (!temp.isValid() || !source.open(QIODevice::ReadOnly) || !hash.addData(&source) ||
      !QFile::copy(archive, file.fileName()))
    return false;
  package.hash = hash.result();
  QProcess job;
  if (!prepareHelper(job, true))
    return false;
  auto env = job.processEnvironment();
  env.insert("DELL_EXE", QDir::toNativeSeparators(QFileInfo(executable).absoluteFilePath()));
  job.setProcessEnvironment(env);
  job.start();
  if (!job.waitForFinished(120000) || job.exitCode() || job.exitStatus() != QProcess::NormalExit) {
    qWarning() << job.readAllStandardError().left(1600);
    return false;
  }
  const auto result = QJsonDocument::fromJson(job.readAllStandardOutput()).object();
  qInfo() << result;
  return !result.value("signer").toString().isEmpty();
}
#endif

void Updater::verifyWindows() {
  setPhase("verifying");
  auto *job = new QProcess(this);
  if (!prepareHelper(*job, true)) {
    job->deleteLater();
    cleanup();
    return setPhase("failed");
  }
  connect(job, &QProcess::errorOccurred, this, [this, job](auto error) {
    if (error == QProcess::FailedToStart) {
      job->deleteLater();
      cleanup();
      setPhase("failed");
    }
  });
  connect(job, &QProcess::finished, this, [this, job](int code, auto status) {
    job->deleteLater();
    const auto result = QJsonDocument::fromJson(job->readAllStandardOutput()).object();
    signer = result["signer"].toString();
    if (code || status != QProcess::NormalExit ||
        (signer != "unsigned" && !QRegularExpression("^[0-9A-F]{40}$").match(signer).hasMatch())) {
      cleanup();
      return setPhase("signatureFailed");
    }
    signature = signer == "unsigned" ? "unsigned" : "signed";
    publisher = result["name"].toString().left(120);
    setPhase("ready");
  });
  QTimer::singleShot(120000, job, [job] {
    if (job->state() != QProcess::NotRunning)
      job->kill();
  });
  job->start();
}
#endif

void Updater::launchInstaller() {
#ifdef UPDATE_TEST
  // Test binaries never launch system installers.
  setPhase("installFailed");
#elif defined(Q_OS_WIN)
  QProcess job;
  if (signer.isEmpty() || !prepareHelper(job, false))
    return setPhase("installFailed");
  if (!job.startDetached())
    return setPhase("installFailed");
  directory.clear(); // The waiting process owns cleanup after this point.
  emit exiting();
  QCoreApplication::quit();
#else
  launchLinux();
#endif
}
} // namespace Updates
