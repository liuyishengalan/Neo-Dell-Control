#pragma once
#include "catalog.h"
#include <QCryptographicHash>
#include <QDate>
#include <QLocale>
#include <QRegularExpression>
#include <QUrl>

namespace Support {
using Regex = QRegularExpression;

inline bool validTag(const QString &tag) {
  return tag.size() == 7 && Regex("^[A-Z0-9]{7}$").match(tag).hasMatch();
}

inline QString httpFailure(int status) {
  switch (status) {
  case 401:
  case 407:
    return "authentication";
  case 403:
    return "denied";
  case 429:
    return "rateLimit";
  default:
    return "network";
  }
}

inline QString failureLabel(const QString &error) {
  if (error == "authentication")
    return "SupportAuthentication";
  if (error == "rateLimit")
    return "SupportRateLimit";
  if (error == "denied")
    return "SupportDenied";
  if (error == "coverage")
    return "SupportNoDate";
  if (error == "network" || error == "renderer")
    return "SupportLoadFailed";
  if (error == "timeout")
    return "SupportTimeout";
  return "SupportClosed";
}

inline QString key(const QString &tag) {
  return QCryptographicHash::hash(tag.toUtf8(), QCryptographicHash::Sha256)
      .toBase64(QByteArray::Base64UrlEncoding | QByteArray::OmitTrailingEquals);
}

inline bool matches(const QString &model, const QString &name) {
  if (model.trimmed().isEmpty() || name.size() < 3 || name.size() > 80 ||
      name.contains('\n'))
    return false;
  if (model.contains("MB16250", Qt::CaseInsensitive) ||
      model.contains("Pro Max", Qt::CaseInsensitive))
    return Regex("(?i)MB16250|Pro Max (16 Plus|Plus 16)")
        .match(name)
        .hasMatch();
  if (model.contains("DA16260", Qt::CaseInsensitive))
    return name.contains("DA16260", Qt::CaseInsensitive) || name == "XPS 16";
  return model.contains(name, Qt::CaseInsensitive) ||
         name.contains(model, Qt::CaseInsensitive);
}

inline const QVariantMap &patterns() {
  static const auto rules = catalog("DellSupport");
  return rules;
}
inline QString date(QString input) {
  const QStringList formats = {"yyyy-M-d",
                               "yyyy/M/d",
                               "MMM d, yyyy",
                               "MMMM d, yyyy",
                               "d MMM yyyy",
                               "d MMMM yyyy",
                               patterns()["DateFormat"].toString()};
  for (auto &f : formats) {
    auto d = QLocale::c().toDate(input.trimmed(), f);
    if (d.isValid())
      return d.toString(Qt::ISODate);
  }
  return {};
}
inline QString photo(const QUrl &url) {
  static const Regex path(
      R"((?i)^/is/image/DellContent/[\w./-]+/product-images/[\w./-]+/spi/[\w./-]+\.psd$)");
  if (url.scheme() != "https" || url.host() != "i.dell.com" ||
      url.port(443) != 443 || !url.userInfo().isEmpty() ||
      !path.match(url.path()).hasMatch() || url.path().contains(".."))
    return {};
  return "https://i.dell.com" + url.path() +
         "?fmt=png-alpha&wid=1050&fit=constrain,1";
}
inline bool denied(const QString &body) {
  static const Regex error(
      R"((?im)^\s*Access Denied\s*$|errors\.edgesuite\.net/|you don.t have permission to access)");
  return error.match(body.left(4096)).hasMatch();
}

inline QVariantMap withCoverage(QVariantMap result, QString body) {
  auto rule = [](QString id) { return patterns()[id].toString(); };
  body = body.simplified();
  auto dates = Regex(rule("Expiry") + rule("Date")).globalMatch(body);
  if (!dates.hasNext())
    return result;
  auto end = dates.next();
  auto until = date(end.captured(1));
  if (until.isEmpty())
    return result;
  // The overview and the expanded panel can repeat the same expiry.
  while (dates.hasNext()) {
    if (date(dates.next().captured(1)) != until)
      return result;
  }
  auto pos = qMax(qsizetype(0), end.capturedStart() - 180);
  auto scope = body.mid(pos, end.capturedStart() - pos + 100);
  if (!Regex(rule("Scope")).match(scope).hasMatch())
    return result;
  auto plan =
      Regex("(?i)(?:Dell Care|ProSupport|Premium Support|Basic Support|Basic "
            "Onsite)(?: Plus| Premium| Flex for Data Center)?")
          .match(scope)
          .captured();
  auto since =
      date(Regex(rule("Start") + rule("Date")).match(scope).captured(1));
  result["plan"] = plan.isEmpty() ? QString("Dell Support") : plan;
  result["since"] = since <= until ? since : QString();
  result["until"] = until;
  return result;
}
inline QVariantMap parse(const QString &tag, const QStringList &page,
                         const QString &model = {}) {
  if (!validTag(tag) || page.size() < 2)
    return {};
  auto rule = [](QString id) { return patterns()[id].toString(); };
  auto body = page[0].left(80000);
  if (denied(body))
    return {};
  body.replace(QChar(0x00a0), ' ').remove(QChar(0x200b));
  auto tags = Regex(rule("Tag")).globalMatch(body);
  if (!tags.hasNext())
    return {};
  auto m = tags.next();
  if (m.captured(1).toUpper() != tag)
    return {};
  while (tags.hasNext())
    if (tags.next().captured(1).toUpper() != tag)
      return {};
  // The overview sometimes inserts a specifications link before the tag.
  // Only use a nearby, visible heading that matches this computer.
  const auto above = body.left(m.capturedStart()).right(480).trimmed().split('\n');
  const auto headings = page[1].split('\n');
  QString name;
  for (auto it = above.crbegin(); it != above.crend(); ++it) {
    const auto candidate = it->simplified();
    if (candidate.size() < 3 || candidate.size() > 80 ||
        !candidate.contains(Regex("[0-9]")) ||
        candidate.contains(tag, Qt::CaseInsensitive))
      continue;
    for (const auto &heading : headings) {
      if (heading.simplified() == candidate) {
        if (!model.isEmpty() && !matches(model, candidate))
          return {};
        name = candidate;
        break;
      }
    }
    if (!name.isEmpty())
      break;
  }
  if (name.isEmpty())
    return {};
  QVariantMap result{{"key", key(tag)},
                     {"name", name},
                     {"synced", QDate::currentDate().toString(Qt::ISODate)}};
  for (int i = 2; i < page.size(); ++i) {
    const auto src = photo(QUrl(page[i], QUrl::StrictMode));
    if (src.isEmpty() || src.contains(tag, Qt::CaseInsensitive))
      continue;
    if (result.contains("image") && result["image"] != src) {
      result.remove("image");
      break;
    }
    result["image"] = src;
  }
  return withCoverage(result, body);
}

// Browser text may include navigation, intervening labels and repeated details.
// Reject conflicting identities and dates before presenting a local preview.
inline QVariantMap coverageFromText(const QString &tag, const QString &model,
                                    QString body, QString *error = nullptr) {
  auto reject = [error](QString message) {
    if (error)
      *error = message;
    return QVariantMap{};
  };
  if (error)
    error->clear();
  if (body.isEmpty() || body.size() > 200000)
    return reject("Copy the product heading, Service Tag and warranty details, "
                  "then paste again.");
  if (denied(body))
    return reject("Dell denied access. Copy the product page from a working "
                  "browser tab.");
  body.replace(QChar(0x00a0), ' ').remove(QChar(0x200b));
  auto tags = Regex(patterns()["Tag"].toString()).globalMatch(body);
  if (!validTag(tag) || !tags.hasNext())
    return reject("Include the Service Tag line from the device overview.");
  QString name;
  while (tags.hasNext()) {
    auto m = tags.next();
    if (m.captured(1).toUpper() != tag)
      return reject("The copied Service Tag does not match this computer.");
    // Restrict the model check to the heading near this tag.
    auto heading = body.sliced(qMax(qsizetype(0), m.capturedStart() - 480),
                               qMin(qsizetype(480), m.capturedStart()))
                       .trimmed()
                       .split('\n');
    for (auto it = heading.crbegin(); it != heading.crend(); ++it) {
      auto line = it->simplified();
      if (!line.contains(tag, Qt::CaseInsensitive) &&
          line.contains(Regex("[0-9]")) && matches(model, line)) {
        name = line;
        break;
      }
    }
  }
  if (name.isEmpty())
    return reject(
        "Include this computer’s product name above the Service Tag.");
  auto result =
      withCoverage({{"key", key(tag)},
                    {"name", name},
                    {"synced", QDate::currentDate().toString(Qt::ISODate)}},
                   body);
  if (!result.contains("until"))
    return reject("Copy the warranty section with one clear end date, along "
                  "with the device name and Service Tag.");
  return result;
}
} // namespace Support
