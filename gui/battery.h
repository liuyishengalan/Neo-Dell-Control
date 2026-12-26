#pragma once

#include <QDate>
#include <QList>
#include <QSettings>
#include <QVariantMap>

namespace Battery {
// The monitor runs on the GUI sample callback, even while the window is hidden.
// Only one full-charge observation per local day survives the session.
class Monitor {
public:
  bool observe(QVariantMap &sample, qint64 now, QDate today);
  const QVariantList &history() const { return points; }
  void resetPower();

private:
  struct Rate { qint64 at; double watts; };
  QList<Rate> rates;
  QString pack, historyKey;
  QDate recorded;
  QVariantList points;
  QSettings settings;
  bool record(const QString &key, double full, QDate today);
  int estimate(const QVariantMap &row, qint64 now);
};
} // namespace Battery
