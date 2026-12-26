#include "dellcatalog.h"
#include <QCryptographicHash>
#include <QDomDocument>
#include <QDate>
#include <QLocale>
#include <QFutureWatcher>
#include <QNetworkReply>
#include <QRegularExpression>
#include <QSet>
#include <QTimer>
#include <QVersionNumber>
#include <QXmlStreamReader>
#include <QtConcurrent/QtConcurrentRun>

namespace DellCatalog {
namespace {
bool matches(const QString &s, const QString &expression) {
  return QRegularExpression(QRegularExpression::anchoredPattern(expression)).match(s).hasMatch();
}

QDomElement document(const QByteArray &xml, const QString &tag) {
  if (xml.isEmpty() || xml.size() > maxXml) return {};
  // No external resources, entities or unbounded nesting from remote data.
  QXmlStreamReader reader(xml);
  int depth = 0;
  int nodes = 0;
  while (!reader.atEnd()) {
    auto token = reader.readNext();
    if (token == QXmlStreamReader::DTD || token == QXmlStreamReader::EntityReference) return {};
    if (token == QXmlStreamReader::StartElement && (++depth > 32 || ++nodes > 350000)) return {};
    if (token == QXmlStreamReader::EndElement) --depth;
  }
  QDomDocument doc;
  if (reader.hasError() || !doc.setContent(xml)) return {};
  auto root = doc.documentElement();
  return root.tagName() == tag ? root : QDomElement{};
}

bool supports(const QDomElement &parent, const QString &sku) {
  const auto systems = parent.firstChildElement("SupportedSystems");
  for (auto brand = systems.firstChildElement("Brand"); !brand.isNull(); brand = brand.nextSiblingElement("Brand"))
    for (auto item = brand.firstChildElement("Model"); !item.isNull(); item = item.nextSiblingElement("Model"))
      if (item.attribute("systemID").toUpper() == sku && item.attribute("systemIDType", "BIOS") == "BIOS")
        return true;
  return false;
}

QVersionNumber number(const QString &s) {
  static const QRegularExpression pattern(R"(\A[0-9]{1,8}(?:\.[0-9]{1,8}){1,5}\z)");
  return pattern.match(s).hasMatch() ? QVersionNumber::fromString(s).normalized() : QVersionNumber{};
}

QString hardware(const QDomElement &el) {
  if (el.tagName() == "Generic") return el.text().trimmed().toUpper();
  if (el.tagName() != "PCIInfo") return {};
  const auto ven = el.attribute("vendorID").toUpper(), dev = el.attribute("deviceID").toUpper();
  const auto sv = el.attribute("subVendorID").toUpper(), sd = el.attribute("subDeviceID").toUpper();
  static const QRegularExpression hex(R"(\A[0-9A-F]{4}\z)");
  if (!hex.match(ven).hasMatch() || !hex.match(dev).hasMatch()) return {};
  const auto base = "PCI\\VEN_" + ven + "&DEV_" + dev;
  if (sv.isEmpty() && sd.isEmpty()) return base;
  if (!hex.match(sv).hasMatch() || !hex.match(sd).hasMatch()) return {};
  return base + "&SUBSYS_" + sd + sv;
}

bool supportsWindows(const QDomElement &el, const System &system) {
  auto os = el.firstChildElement("SupportedOperatingSystems").firstChildElement("OperatingSystem");
  const QString version = system.windowsBuild >= 22000 ? "Windows 11" : "Windows 10";
  for (; !os.isNull(); os = os.nextSiblingElement("OperatingSystem")) {
    if (os.attribute("osArch").compare(system.arch, Qt::CaseInsensitive) == 0 &&
        os.firstChildElement("Display").text().trimmed().startsWith(version))
      return true;
  }
  return false;
}

void findDrivers(const QDomElement &item, const System &system, QMap<QString, QVariantMap> &hits) {
  if (system.drivers.isEmpty() || system.windowsBuild < 10240 || !supportsWindows(item, system)) return;
  bool ok = false;
  int base = item.attribute("baseBuildNumber", "0").toInt(&ok);
  if (!ok || base > system.windowsBuild) return;

  // DCH packages may contain several sets of INF files for different builds.
  // Use the newest applicable group and compare *device* versions, not the
  // marketing version of the installer or its Axx packaging revision.
  QSet<QString> guids;
  auto group = item.firstChildElement("DeviceGroup");
  const bool grouped = !group.isNull();
  int best = -1;
  for (; !group.isNull(); group = group.nextSiblingElement("DeviceGroup")) {
    const auto os = group.firstChildElement("OperatingSystem");
    int build = os.attribute("buildNumber").toInt(&ok);
    if (!ok || build < 0 || build > system.windowsBuild || build < best ||
        os.attribute("osArch").compare(system.arch, Qt::CaseInsensitive)) continue;
    if (build > best) guids.clear();
    best = build;
    for (auto id = group.firstChildElement("Device"); !id.isNull(); id = id.nextSiblingElement("Device"))
      guids.insert(id.text().trimmed());
  }
  const auto label = item.firstChildElement("Name").firstChildElement("Display").text().simplified().left(150);
  if (label.isEmpty()) return;
  const auto date = QLocale::c().toDate(item.attribute("releaseDate"), "MMMM d, yyyy");
  const auto release = item.attribute("releaseID");
  const auto devices = item.firstChildElement("SupportedDCHDevices");
  for (auto dev = devices.firstChildElement("Device"); !dev.isNull(); dev = dev.nextSiblingElement("Device")) {
    if (dev.attribute("infType") != "base" || dev.attribute("componentType") != "DRVR" ||
        (grouped && !guids.contains(dev.attribute("guid")))) continue;
    const auto target = dev.attribute("version");
    const auto proposed = number(target);
    if (proposed.isNull()) continue;
    for (auto hw = dev.firstChildElement(); !hw.isNull(); hw = hw.nextSiblingElement()) {
      const auto id = hardware(hw);
      if (id.isEmpty() || !system.drivers.contains(id)) continue;
      const auto installed = system.drivers.value(id);
      const auto current = number(installed);
      if (current.isNull() || proposed <= current) continue;
      // One package often bundles many different INF versions. Avoid
      // presenting historical releases once a newer bundle matches.
      const auto key = dev.attribute("componentID", label);
      const auto previous = hits.value(key);
      if (!previous.isEmpty()) {
        const auto oldDate = previous.value("date").toDate();
        if (date < oldDate) continue;
        if (date == oldDate && previous.value("release") != release &&
            number(previous.value("latest").toString()) >= proposed) continue;
        if (previous.value("release") == release) continue;
      }
      hits[key] = {{"name", label}, {"current", installed}, {"latest", target},
                   {"release", release}, {"date", date}};
    }
  }
}

QVariantMap results(const System &sys, const QString &status) {
  return {{"status", status}, {"current", sys.bios}, {"drivers", sys.packages},
          {"source", sys.packageSource}};
}
} // namespace

Manifest lookup(const QByteArray &xml, const QString &sku) {
  if (!matches(sku, "[0-9A-F]{4}")) return {};
  const auto root = document(xml, "ManifestIndex");
  const Manifest invalid{{}, {}, {}, -1};
  if (root.isNull()) return invalid;
  bool matched = false;
  for (auto g = root.firstChildElement("GroupManifest"); !g.isNull(); g = g.nextSiblingElement("GroupManifest")) {
    if (g.attribute("type") != "MTPDK" || !supports(g, sku)) continue;
    matched = true;
    auto latest = g.attribute("latest");
    if (latest.isEmpty()) continue;
    for (auto info = g.firstChildElement("ManifestInformation"); !info.isNull();
         info = info.nextSiblingElement("ManifestInformation")) {
      if (info.attribute("id") != latest) continue;
      const auto path = info.attribute("path");
      const int size = info.attribute("size").toInt();
      if (!matches(path, "FOLDER[A-Za-z0-9]+/[0-9]+/[A-Za-z0-9_-]+[.]cab") ||
          size <= 0 || size > maxCab) continue;
      auto hash = info.firstChildElement("Cryptography").firstChildElement("Hash");
      for (; !hash.isNull(); hash = hash.nextSiblingElement("Hash")) {
        const auto hex = hash.text().trimmed();
        if (hash.attribute("algorithm") == "SHA256" && matches(hex, "[0-9a-fA-F]{64}"))
          return {latest, path, QByteArray::fromHex(hex.toLatin1()), size};
      }
    }
  }
  return matched ? invalid : Manifest{};
}

QVariantMap compare(const QByteArray &xml, const QString &id, const System &system) {
  const auto root = document(xml, "Manifest");
  if (id.isEmpty() || root.attribute("identifier") != id || !matches(system.sku, "[0-9A-F]{4}"))
    return results(system, "failed");
  auto out = results(system, "ready");
  QMap<QString, QVariantMap> hits;
  QVersionNumber newest;
  bool model = false;
  for (auto el = root.firstChildElement("SoftwareComponent"); !el.isNull(); el = el.nextSiblingElement("SoftwareComponent")) {
    const auto type = el.firstChildElement("ComponentType").attribute("value");
    if ((type != "BIOS" && type != "DRVR") || !supports(el, system.sku)) continue;
    model = true;
    const auto release = el.attribute("releaseID");
    if (!matches(release, "[a-zA-Z0-9]{5}")) continue;
    if (type == "DRVR") {
      findDrivers(el, system, hits);
      continue;
    }
    const auto ver = el.attribute("vendorVersion");
    const auto candidate = number(ver);
    if (candidate.isNull() || candidate <= newest) continue;
    newest = candidate;
    out["latest"] = ver;
    out["release"] = release;
    out["date"] = el.attribute("releaseDate").left(40);
  }
  if (!model) return results(system, "unavailable");
  const auto current = number(system.bios);
  if (!current.isNull() && !newest.isNull())
    out["biosState"] = current < newest ? "newer" : "current";
  if (system.windowsBuild && !system.drivers.isEmpty()) {
    QVariantList packages;
    QSet<QString> seen;
    for (const auto &hit : hits) {
      const auto key = hit["release"].toString();
      if (seen.contains(key)) continue;
      seen.insert(key);
      packages.append(hit);
    }
    out["drivers"] = packages;
    out["source"] = "Dell";
  }
  return out;
}

namespace {
// Work on owned copies. A worker that finishes after the window closes
// must not touch either the GUI or a deleted network reply.
template<class Job, class Done>
void background(QObject *owner, Job work, Done done) {
  using T = decltype(work());
  auto *watcher = new QFutureWatcher<T>(owner);
  QObject::connect(watcher, &QFutureWatcher<T>::finished, owner, [watcher, done] {
    watcher->deleteLater();
    done(watcher->result());
  });
  watcher->setFuture(QtConcurrent::run(work));
}
} // namespace

void Scanner::start() {
  if (scanning) return;
  scanning = true;
  background(this, [] {
    auto sys = identify();
    if (!sys.sku.isEmpty()) inventory(sys);
    return sys;
  }, [this](const System &sys) {
    machine = sys;
    if (!matches(machine.sku, "[0-9A-F]{4}")) {
      complete(results(machine, "unavailable"));
      return;
    }
    fetch({});
  });
}

void Scanner::fetch(Manifest manifest) {
  if (!network) network = new QNetworkAccessManager(this);
  const QString path = manifest.path.isEmpty() ? QString("catalog/CatalogIndexPC.cab") : manifest.path;
  QNetworkRequest request(QUrl("https://downloads.dell.com/" + path));
  request.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::ManualRedirectPolicy);
  request.setAttribute(QNetworkRequest::CookieLoadControlAttribute, QNetworkRequest::Manual);
  request.setAttribute(QNetworkRequest::CookieSaveControlAttribute, QNetworkRequest::Manual);
  request.setRawHeader("User-Agent", "Neo-Dell-Control/" DELL_RELEASE_TAG);
  request.setRawHeader("Accept-Encoding", "identity");
  auto *reply = network->get(request);
  reply->setReadBufferSize(maxCab + 1);
  QTimer::singleShot(20000, reply, [reply] { if (reply->isRunning()) reply->abort(); });
  connect(reply, &QNetworkReply::readyRead, reply, [reply] {
    if (reply->bytesAvailable() > maxCab) reply->abort();
  });
  connect(reply, &QNetworkReply::finished, this, [this, reply, manifest] {
    reply->deleteLater();
    if (reply->error() != QNetworkReply::NoError ||
        reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt() != 200 ||
        reply->bytesAvailable() > maxCab) {
      complete(results(machine, "offline"));
      return;
    }
    const QByteArray cab = reply->readAll();
    if (manifest.path.isEmpty()) {
      background(this, [cab, sku = machine.sku] {
        return lookup(unpack(cab), sku);
      }, [this](const Manifest &record) {
        if (record.size <= 0)
          complete(results(machine, record.size < 0 ? "failed" : "unavailable"));
        else
          fetch(record);
      });
    } else {
      background(this, [cab, manifest, sys = machine] {
        if (cab.size() != manifest.size ||
            QCryptographicHash::hash(cab, QCryptographicHash::Sha256) != manifest.digest)
          return results(sys, "failed");
        return compare(unpack(cab), manifest.id, sys);
      }, [this](const QVariantMap &result) { complete(result); });
    }
  });
}

void Scanner::complete(QVariantMap result) {
  scanning = false;
  machine = {};
  emit finished(result);
}
} // namespace DellCatalog
