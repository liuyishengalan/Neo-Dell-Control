#include "productphoto.h"
#include "windowsupport.h"
#include <QCoreApplication>
#include <QDebug>
int main(int argc, char **argv) {
  QCoreApplication app(argc, argv);
  QString tag = "ABC1234";
  QStringList page = {
      "Dell Pro Max 16 Plus\nService Tag: ABC1234\nWarranty ProSupport Plus "
      "Start date: March 1, 2025 End date: 24 March 2028",
      "Dell Pro Max 16 Plus",
      "https://i.dell.com/is/image/DellContent/files/product-images/pro/spi/"
      "mb16250.psd"};
  auto result = Support::parse(tag, page);
  if (result["until"] != "2028-03-24" || result["since"] != "2025-03-01" ||
      result["plan"] != "ProSupport Plus" ||
      result["image"].toString().isEmpty() ||
      result["key"] != Support::key(tag)) {
    qWarning() << result;
    return 1;
  }
  const QString model = "Dell Pro Max 16 Plus MB16250";
  auto expanded = page;
  expanded[0].replace("Service Tag: ", "View system specifications\nService Tag:\u00a0");
  const auto delayed = Support::parse(tag, expanded, model);
  if (delayed != result || !Support::parse(tag, expanded, "XPS DA16260").isEmpty())
    return 22;
  expanded.append(QString(page[2]).replace("mb16250", "another"));
  const auto ambiguous = Support::parse(tag, expanded, model);
  if (ambiguous.contains("image") || ambiguous["until"] != "2028-03-24")
    return 23;
  expanded[0] += "\nService Tag: XYZ9876";
  if (!Support::parse(tag, expanded, model).isEmpty())
    return 24;
  expanded = page;
  expanded[0].prepend("Access Denied\n");
  if (!Support::parse(tag, expanded, model).isEmpty())
    return 25;
  if (Support::failureLabel(Support::httpFailure(401)) != "SupportAuthentication" ||
      Support::httpFailure(407) != "authentication" ||
      Support::failureLabel(Support::httpFailure(403)) != "SupportDenied" ||
      Support::failureLabel(Support::httpFailure(429)) != "SupportRateLimit" ||
      Support::failureLabel(Support::httpFailure(503)) != "SupportLoadFailed")
    return 26;
  QStringList fields{
      Support::key(tag), page[1],      result["image"].toString(),
      "ProSupport Plus", "2025-03-01", "2028-03-24"};
  auto wire = [&]() { return fields.join('\n').toUtf8().toBase64() + "\r\n"; };
  const auto windows = Support::windowsResult(wire(), tag, model);
  if (windows["until"] != result["until"] ||
      windows["image"] != result["image"] ||
      !Support::windowsResult(wire(), "ABC1235", model).isEmpty() ||
      !Support::windowsResult(wire(), tag, "XPS DA16260").isEmpty() ||
      !Support::windowsResult("invalid", tag, model).isEmpty())
    return 20;
  fields[5].clear();
  fields[2] = "https://example.org/device.png";
  auto partial = Support::windowsResult(wire(), tag, model);
  if (partial["name"] != page[1] || partial.contains("until") ||
      partial.contains("image"))
    return 21;
  if (!Support::parse("ABC1235", page).isEmpty() ||
      Support::matches("MB16250", "Dell XPS 16"))
    return 2;
  page[0] += " End date: 2027-11-30";
  if (Support::parse(tag, page).contains("until"))
    return 3;
  page[0] = page[0].section('\n', 0, 1) + "\n" +
            catalog("Fixtures")["WarrantySample"].toString();
  page[2].replace("i.dell.com", "i.dell.com.example.org");
  auto local = Support::parse(tag, page);
  if (local.contains("image") || local["until"] != "2028-03-24") {
    qWarning() << local;
    return 4;
  }
  page[1] = "Unknown";
  if (!Support::parse(tag, page).isEmpty())
    return 5;
  auto pasted = [&](QString body) {
    return Support::coverageFromText(tag, "MB16250", body);
  };
  if (pasted(page[0])["until"] != "2028-03-24" ||
      !pasted(page[0] + "\nService Tag: XYZ9876").isEmpty() ||
      !pasted(QString(page[0]).replace(tag, "ABC1235")).isEmpty() ||
      !pasted(QString(page[0]).replace("Pro Max 16 Plus", "XPS 16"))
           .isEmpty() ||
      !pasted(page[0] + " End date: 2029-11-30").isEmpty() ||
      !pasted(page[0].section('\n', 0, 1)).isEmpty() ||
      !pasted("Access Denied\n" + page[0]).isEmpty() ||
      !Support::denied("https://errors.edgesuite.net/18.example") ||
      Support::denied(page[0]))
    return 6;
  const QString browser =
      "Home\nProduct support\nDell Pro Max 16 Plus MB16250\r\n"
      "View system specifications\r\nService Tag:\u00a0abc1234\n"
      "Support Services: ProSupport Plus\nExpires on March 24, 2028\n"
      "Service Tag: ABC1234\nWarranty details\nStart date: 2025-03-01\n"
      "End date: 24 Mar 2028";
  auto copy = pasted(browser);
  if (copy["until"] != "2028-03-24" || copy["since"] != "2025-03-01" ||
      copy["plan"] != "ProSupport Plus" || copy.contains("image") ||
      copy.contains("tag"))
    return 7;
  QString error;
  if (!Support::coverageFromText(tag, "MB16250",
                                 browser + "\nService Tag: OTHER12", &error)
           .isEmpty() ||
      error.isEmpty() || error.contains(tag) ||
      !pasted(browser + "\nEnd date: 2029-12-16").isEmpty() ||
      !pasted(browser + "\nEnd date: 2028-02-31").isEmpty() ||
      !pasted(browser + QString(200000, 'x')).isEmpty())
    return 8;
  const auto url = result["image"].toString().section('?', 0, 0);
  const auto html =
      QString("<picture><source srcset='%1?wid=300 1x'>"
              "<IMG class='device' src='%1?tag=ABC1234&amp;wid=100'>"
              "</picture>")
          .arg(url);
  if (Support::browserPhoto(html, tag) != result["image"] ||
      Support::browserPhoto("<img data-src='" + url.mid(6) + "'>", tag) !=
          result["image"] ||
      !Support::browserPhoto(
           QString(html).replace("i.dell.com", "i.dell.com.example.org"), tag)
           .isEmpty() ||
      !Support::browserPhoto(QString(html).replace("https:", "http:"), tag)
           .isEmpty() ||
      !Support::browserPhoto(QString(html).replace("mb16250", tag), tag)
           .isEmpty() ||
      !Support::browserPhoto("<a href='" + url + "'>Dell</a>", tag).isEmpty() ||
      !Support::browserPhoto(html + QString(html).replace("mb16250", "xps"),
                             tag)
           .isEmpty())
    return 9;
  QImage sample(160, 120, QImage::Format_ARGB32);
  sample.fill(Qt::blue);
  QMimeData mime;
  mime.setData("image/png", Support::encodePhoto(sample));
  if (QImage::fromData(Support::pastedPhoto(&mime)) != sample ||
      !Support::cleanPng("<html>Access Denied</html>").isEmpty() ||
      !Support::cleanPng(mime.data("image/png") + QByteArray(6000000, 'x'))
           .isEmpty() ||
      !Support::encodePhoto(QImage(4000, 10, QImage::Format_RGB32)).isEmpty())
    return 10;
  bool rejected = false;
  Support::downloadPhoto(&app, url + "?tag=ABC1234",
                         [&](QByteArray png) { rejected = png.isEmpty(); });
  if (!rejected)
    return 11;
  return 0;
}
