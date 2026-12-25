#pragma once

#include <QFile>
#include <QVariantMap>
#include <QXmlStreamReader>

inline QVariantMap catalog(const QString &code) {
  QFile file(":/" + code + ".xml");
  QVariantMap result;
  if (!file.open(QIODevice::ReadOnly))
    return result;
  QXmlStreamReader xml(&file);
  while (!xml.atEnd()) {
    if (xml.readNext() != QXmlStreamReader::StartElement)
      continue;
    if (xml.name() == u"resources")
      result["language"] = xml.attributes().value("language").toString();
    if (xml.name() != u"text")
      continue;
    auto key = xml.attributes().value("id").toString();
    result[key] = xml.readElementText();
  }
  return result;
}
