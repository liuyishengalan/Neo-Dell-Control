#include "dellcatalog.h"
#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDebug>
#include <QFile>
#include <QTimer>

using namespace DellCatalog;
#define CHECK(x) do { if (!(x)) { qCritical() << "Failed at line" << __LINE__ << #x; return 1; } } while (false)

static QByteArray read(const QString &path) {
  QFile f(path);
  if (!f.open(QIODevice::ReadOnly)) return {};
  return f.read(maxCab + 1);
}

static void summary(const QVariantMap &result) {
  qInfo() << result.value("status") << result.value("current") << result.value("latest")
          << result.value("release") << result.value("source") << "updates" << result.value("drivers").toList().size();
  for (const auto &entry : result.value("drivers").toList()) {
    auto driver = entry.toMap();
    qInfo() << driver.value("name") << driver.value("current") << driver.value("latest");
  }
}

int main(int argc, char **argv) {
  QCoreApplication app(argc, argv);
  auto args = app.arguments();
  // Installer and CI tests are synthetic. Live and local catalog checks
  // require explicit arguments and never download executable payloads.
  if (args.size() == 2 && args[1] == "--live") {
    Scanner scan;
    QObject::connect(&scan, &Scanner::finished, &app, [](const QVariantMap &result) {
      summary(result);
      QCoreApplication::exit(result.value("status") == "ready" ? 0 : 1);
    });
    QTimer::singleShot(55000, &app, [] { QCoreApplication::exit(2); });
    scan.start();
    return app.exec();
  }
  if (args.size() == 4 && args[1] == "--fixtures") {
    auto sys = identify();
    inventory(sys);
    sys.sku = args[3];
    auto index = unpack(read(args[2] + "/index.cab"));
    CHECK(!index.isEmpty());
    const auto record = lookup(index, sys.sku);
    CHECK(!record.path.isEmpty());
    auto cab = read(args[2] + "/" + record.path.section('/', -1));
    CHECK(cab.size() == record.size && QCryptographicHash::hash(cab, QCryptographicHash::Sha256) == record.digest);
    auto result = compare(unpack(cab), record.id, sys);
    summary(result);
    CHECK(result.value("status") == "ready" && result.contains("latest"));
    return 0;
  }
  CHECK(args.size() == 1);
#ifdef Q_OS_LINUX
  auto apt = driverPackages("apt", "Listing...\nintel-microcode/stable 3.3 amd64 [upgradable from: 3.2]\n"
          "firefox/stable 124 amd64 [upgradable from: 123]\nlinux-firmware/stable 2.0 all [upgradable from: 1.0]\n");
  CHECK(apt.size() == 2 && apt.first().toMap()["current"] == "3.2" && apt.last().toMap()["latest"] == "2.0");
  auto arch = driverPackages("pacman", "nvidia-open 580-1 -> 590-1\nmesa 23.1 -> 24.0\nlinux-lts 101 -> 102\n");
  CHECK(arch.size() == 2 && arch.first().toMap()["name"] == "nvidia-open" && arch.last().toMap()["latest"] == "24.0");
  auto fedora = driverPackages("dnf5", "mesa-dri-drivers.x86_64 26.2-1.fc44 updates\nmesa-dri-drivers.i686 26.2-1.fc44 updates\n"
          "akmod-nvidia.x86_64 3:590-1 updates\nkernel.x86_64 6.18-1.fc44 updates\n");
  CHECK(fedora.size() == 2 && fedora.last().toMap()["latest"] == "3:590-1");
  CHECK(driverPackages("dnf", "bad data\nlinux-firmware.noarch 33 updates\n").size() == 1);
#endif
  const QByteArray model = R"(<SupportedSystems><Brand><Model systemID="0D12" systemIDType="BIOS"/></Brand></SupportedSystems>)";
  const QByteArray index = "<ManifestIndex><GroupManifest type=\"MTPDK\" latest=\"key\">" + model +
    R"(<ManifestInformation id="old"/><ManifestInformation id="key" path="FOLDER123M/1/model_0D12.cab" size="300">
    <Cryptography><Hash algorithm="SHA256">)" + QByteArray(64, '1') + R"(</Hash></Cryptography>
    </ManifestInformation></GroupManifest></ManifestIndex>)";
  CHECK(lookup(index, "0D12").size == 300);
  CHECK(lookup(index, "0DBA").path.isEmpty());
  for (const auto &bad : {"../foo", "aaa///", "https://other.invalid/file"})
    CHECK(lookup(QByteArray(index).replace("model_0D12", bad), "0D12").path.isEmpty());
  CHECK(lookup(QByteArray(index).replace("SHA256", "MD5"), "0D12").size < 0);
  CHECK(lookup(QByteArray(index).replace("300", "17000000"), "0D12").size < 0);
  CHECK(lookup(QByteArray(index).replace("MTPDK", "other"), "0D12").size == 0);
  CHECK(lookup("<!DOCTYPE test>" + index, "0D12").size < 0);
  CHECK(lookup(index.left(50), "0D12").size < 0);
  CHECK(unpack("abc").isEmpty() && unpack("MSCF" + QByteArray(90, '\xff')).isEmpty());
  const QByteArray bios = "<SoftwareComponent vendorVersion=\"3.10.0\" releaseID=\"ABCDE\">" + model +
      "<ComponentType value=\"BIOS\"/></SoftwareComponent>";
  const QByteArray driver = R"(<SoftwareComponent vendorVersion="7.0" releaseID="YZ341">)" + model +
    R"(<ComponentType value="DRVR"/><Name><Display>Network</Display></Name>
       <SupportedOperatingSystems><OperatingSystem osArch="x64"><Display>Windows 11</Display></OperatingSystem></SupportedOperatingSystems>
       <DeviceGroup><OperatingSystem osArch="x64" buildNumber="22621"/><Device>guid</Device></DeviceGroup>
       <SupportedDCHDevices><Device guid="guid" infType="base" componentType="DRVR" version="2.1.5.3">
       <PCIInfo vendorID="8086" deviceID="125C" subDeviceID="1111" subVendorID="1028"/>
       </Device></SupportedDCHDevices></SoftwareComponent>)";
  QByteArray xml = "<Manifest identifier=\"key\">" + bios + QByteArray(bios).replace("3.10.0", "3.9.0")
      + driver + driver + "</Manifest>";
  System sys;
  sys.sku = "0D12";
  sys.bios = "3.8.0";
  sys.windowsBuild = 26100;
  sys.arch = "x64";
  const QString hw = "PCI\\VEN_8086&DEV_125C&SUBSYS_11111028";
  sys.drivers[hw] = "2.1.4.23";
  auto result = compare(xml, "key", sys);
  CHECK(result.value("biosState") == "newer" && result.value("latest") == "3.10.0");
  CHECK(result.value("drivers").toList().size() == 1);
  CHECK(result.value("drivers").toList().first().toMap().value("latest") == "2.1.5.3");
  CHECK(compare(xml, "wrong", sys).value("status") == "failed");
  auto old = QByteArray(driver).replace("YZ341", "YZ328").replace("version=\"2.1.5.3\"", "version=\"3.0\"")
      .replace("<SoftwareComponent ", "<SoftwareComponent releaseDate=\"January 10, 2025\" ");
  auto recent = QByteArray(driver).replace("<SoftwareComponent ", "<SoftwareComponent releaseDate=\"March 20, 2025\" ");
  auto bundled = compare("<Manifest identifier=\"key\">" + recent + old + "</Manifest>", "key", sys);
  CHECK(bundled.value("drivers").toList().size() == 1);
  CHECK(bundled.value("drivers").toList().first().toMap().value("release") == "YZ341");
  for (const auto &bad : {QByteArray(xml).replace("1111", "1112"), QByteArray(xml).replace("x64", "ARM64"),
                          QByteArray(xml).replace("22621", "27000"), QByteArray(xml).replace("base", "extension"),
                          QByteArray(xml).replace("Windows 11", "Windows 10"), QByteArray(xml).replace("guid</Device>", "other</Device>")})
    CHECK(compare(bad, "key", sys).value("drivers").toList().isEmpty());
  sys.bios = "3.10";
  sys.drivers[hw] = "2.1.5.3";
  result = compare(xml, "key", sys);
  CHECK(result.value("biosState") == "current" && result.value("drivers").toList().isEmpty());
  sys.bios = "unknown";
  sys.sku = "0D12";
  CHECK(!compare(xml, "key", sys).contains("biosState"));
  CHECK(!compare(QByteArray(xml).replace("ABCDE", "a?id="), "key", sys).contains("release"));
  sys.sku = "0E86";
  CHECK(compare(xml, "key", sys).value("status") == "unavailable");
  return 0;
}
