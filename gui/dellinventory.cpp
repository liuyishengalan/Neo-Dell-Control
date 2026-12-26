#include "dellcatalog.h"
#include <QFile>
#include <QDir>
#include <QSet>
#include <memory>
#include <QRegularExpression>
#include <QtEndian>
#ifdef Q_OS_WIN
#include <QOperatingSystemVersion>
#include <QSettings>
#include <QTemporaryDir>
#include <qt_windows.h>
#include <setupapi.h>
#include <initguid.h>
#include <devpkey.h>
#else
#include <QFileInfo>
#include <QProcess>
#include <archive.h>
#include <archive_entry.h>
#endif

namespace DellCatalog {
namespace {
bool dell(const QString &maker) {
  return maker.trimmed().startsWith("Dell", Qt::CaseInsensitive);
}

#ifdef Q_OS_WIN
struct Destination {
  QString file;
  bool extracted = false;
};
UINT CALLBACK cabinet(PVOID context, UINT message, UINT_PTR param, UINT_PTR) {
  auto &dest = *static_cast<Destination *>(context);
  if (message == SPFILENOTIFY_NEEDNEWCABINET) return ERROR_INVALID_DATA;
  if (message == SPFILENOTIFY_FILEINCABINET) {
    auto *info = reinterpret_cast<FILE_IN_CABINET_INFO_W *>(param);
    if (dest.extracted || info->FileSize > maxXml ||
        dest.file.size() >= MAX_PATH || wcscpy_s(info->FullTargetName, MAX_PATH,
          reinterpret_cast<const wchar_t *>(dest.file.utf16())) != 0)
      return FILEOP_ABORT;
    return FILEOP_DOIT;
  }
  if (message == SPFILENOTIFY_FILEEXTRACTED) {
    auto *result = reinterpret_cast<FILEPATHS_W *>(param);
    dest.extracted = result->Win32Error == NO_ERROR;
    return result->Win32Error;
  }
  return NO_ERROR;
}
#else
QString dmi(const char *field) {
  QFile f(QString("/sys/class/dmi/id/") + field);
  return f.open(QIODevice::ReadOnly) ? QString::fromUtf8(f.read(128)).trimmed() : QString{};
}
#endif
} // namespace

System identify() {
  System sys;
#ifdef Q_OS_WIN
  QSettings bios("HKEY_LOCAL_MACHINE\\HARDWARE\\DESCRIPTION\\System\\BIOS", QSettings::NativeFormat);
  if (!dell(bios.value("SystemManufacturer").toString())) return {};
  sys.sku = bios.value("SystemSKU").toString().trimmed().toUpper();
  sys.bios = bios.value("BIOSVersion").toString().trimmed();
  sys.windowsBuild = QOperatingSystemVersion::current().microVersion();
  sys.arch = QSysInfo::currentCpuArchitecture() == "arm64" ? "ARM64" : "x64";
#else
  if (!dell(dmi("sys_vendor"))) return {};
  sys.sku = dmi("product_sku").toUpper();
  sys.bios = dmi("bios_version");
#endif
  return sys;
}

#ifdef Q_OS_WIN
void inventory(System &sys) {
  const HDEVINFO devices = SetupDiGetClassDevsW(nullptr, nullptr, nullptr, DIGCF_ALLCLASSES | DIGCF_PRESENT);
  if (devices == INVALID_HANDLE_VALUE) return;
  QSet<QString> ambiguous;
  auto remember = [&](const QString &id, const QString &version) {
    if (id.isEmpty() || ambiguous.contains(id)) return;
    if (sys.drivers.contains(id) && sys.drivers.value(id) != version) {
      sys.drivers.remove(id);
      ambiguous.insert(id);
    } else {
      sys.drivers.insert(id, version);
    }
  };
  SP_DEVINFO_DATA dev{};
  dev.cbSize = sizeof(dev);
  static const QRegularExpression pci(R"(\A(PCI\\VEN_[0-9A-F]{4}&DEV_[0-9A-F]{4})(?:&|\z))");
  for (DWORD i = 0; SetupDiEnumDeviceInfo(devices, i, &dev); ++i) {
    wchar_t version[128] = {};
    DEVPROPTYPE prop = 0;
    if (!SetupDiGetDevicePropertyW(devices, &dev, &DEVPKEY_Device_DriverVersion, &prop,
        reinterpret_cast<BYTE *>(version), sizeof(version) - sizeof(wchar_t), nullptr, 0)
        || prop != DEVPROP_TYPE_STRING || !*version) continue;
    wchar_t ids[4096] = {};
    DWORD type = 0;
    if (!SetupDiGetDeviceRegistryPropertyW(devices, &dev, SPDRP_HARDWAREID, &type,
        reinterpret_cast<BYTE *>(ids), sizeof(ids) - 2 * sizeof(wchar_t), nullptr)
        || type != REG_MULTI_SZ) continue;
    const auto value = QString::fromWCharArray(version).trimmed();
    for (const auto *s = ids; *s; s += wcslen(s) + 1) {
      auto id = QString::fromWCharArray(s).toUpper();
      remember(id, value);
      const auto match = pci.match(id);
      if (match.hasMatch()) remember(match.captured(1), value);
    }
  }
  SetupDiDestroyDeviceInfoList(devices);
}
#else
// Dell PC driver packages are for Windows. Linux reports only driver and
// firmware packages already installed with updates in the local distro cache.
void inventory(System &sys) {
  QString program;
  QStringList args;
  if (QFileInfo::exists("/usr/bin/apt")) {
    program = "apt";
    args = {"list", "--upgradable"};
  } else if (QFileInfo::exists("/usr/bin/pacman")) {
    program = "pacman";
    args = {"-Qu"};
  } else if (QFileInfo::exists("/usr/bin/dnf5")) {
    program = "dnf5";
    args = {"--cacheonly", "--quiet", "check-upgrade"};
  } else if (QFileInfo::exists("/usr/bin/dnf")) {
    program = "dnf";
    args = {"--cacheonly", "--quiet", "check-update"};
  } else return;

  QProcess job;
  auto env = QProcessEnvironment::systemEnvironment();
  env.insert("LC_ALL", "C");
  job.setProcessEnvironment(env);
  job.setStandardInputFile(QProcess::nullDevice());
  job.start("/usr/bin/" + program, args);
  if (!job.waitForFinished(8000) || job.exitStatus() != QProcess::NormalExit) {
    job.kill();
    job.waitForFinished(500);
    return;
  }
  if (job.exitCode() && !(program.startsWith("dnf") && job.exitCode() == 100)
      && !(program == "pacman" && job.exitCode() == 1 && job.readAllStandardError().isEmpty())) return;
  sys.packageSource = program;
  sys.packages = driverPackages(program, job.readAllStandardOutput());
}

QVariantList driverPackages(const QString &program, const QByteArray &output) {
  QVariantList packages;
  QSet<QString> seen;
  static const QRegularExpression driver(
      R"(\A(?:linux-firmware|intel-(?:ucode|microcode|media-driver)|amd(?:64-microcode|-ucode)|)"
      R"((?:a?kmod-|xorg-x11-drv-)?nvidia|firmware-(?:linux|iwlwifi|realtek|amd-graphics|atheros|intel|sof)|)"
      R"(mesa|libgl1-mesa-dri|(?:intel|realtek|amd|atheros|nvidia|iwlwifi|alsa)-[a-z0-9-]*firmware)"
      R"()(?:[-.][a-z0-9+_.-]+)?\z)");
  for (const auto &line : QString::fromUtf8(output).split('\n')) {
    const auto fields = line.simplified().split(' ');
    if (fields.size() < 3) continue;
    QString name = fields[0], current, latest = fields[1];
    if (program == "apt") {
      if (!name.contains('/') || !line.contains("upgradable from: ")) continue;
      name = name.section('/', 0, 0);
      current = line.section("upgradable from: ", -1).section(']', 0, 0);
    } else if (program == "pacman") {
      if (fields.size() < 4 || fields[2] != "->") continue;
      current = fields[1];
      latest = fields[3];
    } else if (program.startsWith("dnf") && name.contains('.')) {
      name = name.section('.', 0, -2);
    } else continue;
    if (name.size() > 128 || latest.size() > 100 || current.size() > 100 || current == latest ||
        !driver.match(name).hasMatch() || seen.contains(name)) continue;
    seen.insert(name);
    packages.append(QVariantMap{{"name", name}, {"current", current}, {"latest", latest}});
  }
  return packages;
}
#endif

QByteArray unpack(const QByteArray &cab) {
  // Require one complete, bounded XML member. A signed CAB can have a
  // signature after cbCabinet. Never write to any path from the archive.
  if (cab.size() < 56 || cab.size() > maxCab || !cab.startsWith("MSCF")) return {};
  const char *p = cab.constData();
  quint32 end = qFromLittleEndian<quint32>(p + 8);
  quint32 table = qFromLittleEndian<quint32>(p + 16);
  if (end > quint32(cab.size()) || table < 36 || table > end || end - table < 18 ||
      qFromLittleEndian<quint16>(p + 28) != 1 || (p[30] & 3)) return {};
  auto size = qFromLittleEndian<quint32>(p + table);
  auto name = cab.mid(table + 16, 256);
  const auto length = name.indexOf('\0');
  if (!size || size > maxXml || length < 5 ||
      !QRegularExpression(R"(\A[A-Za-z0-9_-]+\.xml\z)", QRegularExpression::CaseInsensitiveOption)
           .match(QString::fromLatin1(name.left(length))).hasMatch()) return {};
#ifdef Q_OS_WIN
  QTemporaryDir tmp;
  if (!tmp.isValid()) return {};
  QFile src(tmp.filePath("source.cab"));
  if (!src.open(QIODevice::WriteOnly | QIODevice::NewOnly) || src.write(cab) != cab.size()) return {};
  src.close();
  Destination dest{QDir::toNativeSeparators(tmp.filePath("catalog.xml"))};
  auto path = QDir::toNativeSeparators(src.fileName());
  if (!SetupIterateCabinetW(reinterpret_cast<const wchar_t *>(path.utf16()), 0, cabinet, &dest) ||
      !dest.extracted) return {};
  QFile xml(dest.file);
  if (!xml.open(QIODevice::ReadOnly) || xml.size() != size) return {};
  return xml.read(size);
#else
  std::unique_ptr<archive, decltype(&archive_read_free)> reader(archive_read_new(), &archive_read_free);
  auto *a = reader.get();
  archive_entry *entry = nullptr;
  if (!a || archive_read_support_format_cab(a) != ARCHIVE_OK ||
      archive_read_open_memory(a, p, cab.size()) != ARCHIVE_OK ||
      archive_read_next_header(a, &entry) != ARCHIVE_OK ||
      archive_entry_filetype(entry) != AE_IFREG || archive_entry_size(entry) != size) return {};
  QByteArray xml(size, Qt::Uninitialized);
  if (archive_read_data(a, xml.data(), size) != size ||
      archive_read_next_header(a, &entry) != ARCHIVE_EOF) return {};
  return xml;
#endif
}
} // namespace DellCatalog
