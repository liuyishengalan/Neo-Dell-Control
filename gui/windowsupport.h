#pragma once
#include "supportdata.h"

namespace Support {
// SupportView.cs sends one Base64-encoded UTF-8 record after its WebView2
// parser has verified the page. Never interpret page HTML in the Qt process.
inline QVariantMap windowsResult(const QByteArray &line, const QString &tag,
                                 const QString &model) {
  if (line.size() > 32768 || !validTag(tag))
    return {};
  const auto bytes = QByteArray::fromBase64(
      line.trimmed(), QByteArray::AbortOnBase64DecodingErrors);
  auto fields = QString::fromUtf8(bytes).split('\n');
  if (fields.size() != 6 || fields[0] != key(tag) || !matches(model, fields[1]))
    return {};
  QVariantMap record{{"key", fields[0]},
                     {"name", fields[1]},
                     {"synced", QDate::currentDate().toString(Qt::ISODate)}};
  if (!fields[2].isEmpty() &&
      photo(QUrl(fields[2], QUrl::StrictMode)) == fields[2])
    record["image"] = fields[2];
  const auto since = QDate::fromString(fields[4], Qt::ISODate);
  const auto until = QDate::fromString(fields[5], Qt::ISODate);
  if (!fields[3].trimmed().isEmpty() && until.isValid() &&
      (fields[4].isEmpty() || (since.isValid() && since <= until))) {
    record["plan"] = fields[3] == "DellSupport" ? "Dell Support" : fields[3];
    record["since"] = fields[4];
    record["until"] = fields[5];
  }
  return record;
}
} // namespace Support
