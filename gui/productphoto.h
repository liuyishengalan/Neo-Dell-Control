#pragma once
#include "supportdata.h"
#include <QBuffer>
#include <QImageReader>
#include <QMimeData>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QTimer>
#include <functional>

namespace Support {
constexpr int maxPhotoBytes = 6000000;

// Browser selections can contain navigation, ads and unrelated links.
// Never render clipboard HTML or follow its original query parameters.
inline QString browserPhoto(const QString &html, const QString &tag) {
  if (html.size() > 4000000 || !validTag(tag))
    return {};
  static const Regex element(R"((?i)<(?:img|source)\s[^<>]{1,8192}>)");
  static const Regex source(
      R"((?i)\s(?:data-)?src(?:set)?\s*=\s*["']?((?:https:)?//i\.dell\.com/[^\s"'<>?#]+))");
  auto images = element.globalMatch(html);
  QString found;
  while (images.hasNext()) {
    auto attrs = source.globalMatch(images.next().captured());
    while (attrs.hasNext()) {
      auto src = attrs.next().captured(1);
      if (src.startsWith("//"))
        src.prepend("https:");
      auto candidate = photo(QUrl(src, QUrl::StrictMode));
      if (candidate.isEmpty() || candidate.contains(tag, Qt::CaseInsensitive))
        continue;
      if (!found.isEmpty() && candidate != found)
        return {};
      found = candidate;
    }
  }
  return found;
}

inline bool validSize(QSize size) {
  return size.width() >= 90 && size.height() > 0 && size.width() <= 3327 &&
         size.height() <= 3327;
}

inline QByteArray encodePhoto(const QImage &image) {
  QBuffer clean;
  if (!validSize(image.size()) || !clean.open(QIODevice::WriteOnly) ||
      !image.save(&clean, "PNG") || clean.size() > maxPhotoBytes)
    return {};
  return clean.data();
}

inline QByteArray cleanPng(QByteArray bytes) {
  if (bytes.size() > maxPhotoBytes || !bytes.startsWith("\x89PNG\r\n\x1a\n"))
    return {};
  QBuffer buffer(&bytes);
  buffer.open(QIODevice::ReadOnly);
  QImageReader reader(&buffer, "PNG");
  reader.setAutoDetectImageFormat(false);
  if (!validSize(reader.size()))
    return {};
  return encodePhoto(reader.read());
}

inline QByteArray pastedPhoto(const QMimeData *mime) {
  if (mime->hasFormat("image/png"))
    return cleanPng(mime->data("image/png"));
  return encodePhoto(qvariant_cast<QImage>(mime->imageData()));
}

inline void downloadPhoto(QObject *owner, const QString &url,
                          std::function<void(QByteArray)> done) {
  const QUrl source(url, QUrl::StrictMode);
  if (url.isEmpty() || photo(source) != url) {
    done({});
    return;
  }
  auto network = new QNetworkAccessManager(owner);
  QNetworkRequest request(source);
  request.setAttribute(QNetworkRequest::RedirectPolicyAttribute,
                       QNetworkRequest::ManualRedirectPolicy);
  auto reply = network->get(request);
  QTimer::singleShot(8000, reply, [reply] {
    if (reply->isRunning())
      reply->abort();
  });
  QObject::connect(reply, &QNetworkReply::readyRead, reply, [reply] {
    if (reply->bytesAvailable() > maxPhotoBytes)
      reply->abort();
  });
  QObject::connect(
      reply, &QNetworkReply::finished, owner, [network, reply, done] {
        network->deleteLater();
        if (reply->error() == QNetworkReply::NoError &&
            reply->attribute(QNetworkRequest::HttpStatusCodeAttribute)
                    .toInt() == 200 &&
            reply->bytesAvailable() <= maxPhotoBytes)
          done(cleanPng(reply->readAll()));
        else
          done({});
      });
}
} // namespace Support
