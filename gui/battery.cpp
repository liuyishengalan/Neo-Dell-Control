#include "battery.h"

#include <QCryptographicHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <cmath>

namespace Battery {
namespace {
constexpr qint64 windowMs = 120000;
constexpr qint64 warmupMs = 10000;
constexpr qint64 staleMs = 6500;
constexpr int daysKept = 365;

double number(const QVariant &v) {
  bool ok = false;
  double n = v.toDouble(&ok);
  return ok && std::isfinite(n) ? n : 0;
}

bool capacity(double wh) { return wh > 0 && wh <= 1000; }

QString keyFor(const QString &id) {
  return "battery/history-v1/" +
         QString::fromLatin1(QCryptographicHash::hash(id.toUtf8(), QCryptographicHash::Sha256).toHex());
}
} // namespace

void Monitor::resetPower() { rates.clear(); }

int Monitor::estimate(const QVariantMap &row, qint64 now) {
  const double watts = -number(row.value("power_W"));
  double wh = number(row.value("now_Wh"));
  const double full = number(row.value("full_Wh"));
  if (row.value("now_Wh").isNull() && capacity(full))
    wh = full * number(row.value("percent")) / 100.0;
  if (row.value("status") != "Discharging" || watts < 0.1 || watts > 1000 ||
      !capacity(wh) || (capacity(full) && wh > full * 1.05)) {
    resetPower();
    return -1;
  }
  if (!rates.isEmpty() && (now < rates.back().at || now - rates.back().at > staleMs))
    resetPower();
  if (!rates.isEmpty() && now == rates.back().at)
    rates.back().watts = watts;
  else
    rates.append(Rate{now, watts});

  // Weight by elapsed time. Fan control and tray monitoring use different cadences.
  const auto cutoff = now - windowMs;
  while (rates.size() > 1 && rates.at(1).at <= cutoff)
    rates.removeFirst();
  const auto span = now - qMax(rates.front().at, cutoff);
  if (span < warmupMs)
    return -1;
  double energy = 0;
  for (qsizetype i = 1; i < rates.size(); ++i) {
    const auto &a = rates.at(i - 1);
    const auto &b = rates.at(i);
    energy += a.watts * double(b.at - qMax(a.at, cutoff));
  }
  const double minutes = 60.0 * wh * span / energy;
  return minutes > 7 * 24 * 60 ? -1 : qMax(1, qRound(minutes));
}

bool Monitor::record(const QString &key, double full, QDate today) {
  if (historyKey == key && recorded == today)
    return false;
  const QDate oldest = today.addDays(1 - daysKept);
  if (historyKey != key || recorded > today) {
    historyKey = key;
    points.clear();
    const auto json = QJsonDocument::fromJson(settings.value(key).toByteArray()).array();
    QDate last;
    for (const auto &entry : json) {
      const auto item = entry.toObject().toVariantMap();
      const auto day = QDate::fromString(item.value("date").toString(), Qt::ISODate);
      const double value = number(item.value("wh"));
      if (!day.isValid() || day < oldest || day > today || day <= last || !capacity(value))
        continue;
      points.append(QVariantMap{{"date", day.toString(Qt::ISODate)}, {"wh", value}});
      last = day;
    }
  }
  while (!points.isEmpty() && points.front().toMap().value("date").toString() < oldest.toString(Qt::ISODate))
    points.removeFirst();
  const auto date = today.toString(Qt::ISODate);
  // Do not rewrite an existing day's data on each poll, restart or wake.
  if (points.isEmpty() || points.back().toMap().value("date").toString() != date) {
    points.append(QVariantMap{{"date", date}, {"wh", full}});
    settings.setValue(key, QJsonDocument::fromVariant(points).toJson(QJsonDocument::Compact));
  }
  recorded = today;
  return true;
}

bool Monitor::observe(QVariantMap &sample, qint64 now, QDate today) {
  auto batteries = sample.value("batteries").toMap();
  if (batteries.isEmpty()) {
    resetPower();
    pack.clear();
    historyKey.clear();
    const bool changed = !points.isEmpty();
    points.clear();
    return changed;
  }
  const auto slot = batteries.contains("BAT0") ? QStringLiteral("BAT0") : batteries.firstKey();
  // The bridge supplies an opaque battery key. Keep it out of diagnostic reports.
  const auto identity = batteries.value(slot).toMap().value("pack_id").toString();
  for (auto it = batteries.begin(); it != batteries.end(); ++it) {
    auto data = it.value().toMap();
    data.remove("pack_id");
    it.value() = data;
  }
  auto row = batteries.value(slot).toMap();
  row.remove("minutes_left");
  const double design = number(row.value("full_design_Wh"));
  const double full = number(row.value("full_Wh"));
  const auto id = sample.value("model").toString() + "|" + slot + "|" + identity;
  bool changed = false;
  if (pack != id) {
    resetPower();
    pack = id;
    historyKey.clear();
    points.clear();
    changed = true;
  }

  if (capacity(full)) {
    const auto key = keyFor(id + "|" + (capacity(design) ? QString::number(design, 'f', 2) : QString()));
    if (!historyKey.isEmpty() && key != historyKey)
      resetPower();
    changed |= record(key, full, today);
    if (capacity(design))
      row["health_pct"] = qRound(1000.0 * qMin(1.0, full / design)) / 10.0;
  }
  if (sample.value("ac_online").toBool())
    resetPower();
  else {
    const int minutes = estimate(row, now);
    if (minutes >= 0)
      row["minutes_left"] = minutes;
  }
  batteries[slot] = row;
  sample["batteries"] = batteries;
  return changed;
}
} // namespace Battery
