#include "battery.h"
#include <QCoreApplication>
#include <QTemporaryDir>
#include <cstdio>

#define CHECK(x) do { if (!(x)) { std::fprintf(stderr, "line %d: %s\n", __LINE__, #x); return 1; } } while (false)

int main(int argc, char **argv) {
  QCoreApplication app(argc, argv);
  QTemporaryDir folder;
  CHECK(folder.isValid());
  QCoreApplication::setOrganizationName("DellControlTests");
  QCoreApplication::setApplicationName("Battery");
  QSettings::setDefaultFormat(QSettings::IniFormat);
  QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, folder.path());
  CHECK(QSettings().fileName().startsWith(folder.path()));

  const QDate today(2026, 2, 1);
  QVariantMap row{{"power_W", -20.}, {"now_Wh", 40.}, {"full_Wh", 72.}, {"full_design_Wh", 90.},
                  {"status", "Discharging"}, {"pack_id", "fixture-pack"}};
  QVariantMap sample;
  Battery::Monitor monitor;
  auto observe = [&](qint64 time, int day = 0, bool ac = false) {
    sample = {{"batteries", QVariantMap{{"BAT0", row}}}, {"ac_online", ac}, {"model", "Fixture"}};
    monitor.observe(sample, time, today.addDays(day));
    return sample.value("batteries").toMap().value("BAT0").toMap();
  };
  auto start = observe(0);
  CHECK(!start.contains("minutes_left") && !start.contains("pack_id"));
  CHECK(start.value("health_pct").toDouble() == 80.);
  CHECK(monitor.history().size() == 1);
  CHECK(!observe(5000).contains("minutes_left"));
  CHECK(observe(10000).value("minutes_left").toInt() == 120);
  row["power_W"] = -40.;
  observe(10000);
  observe(11000);
  observe(16000);
  CHECK(observe(20000).value("minutes_left").toInt() == 80);
  for (int t = 22000; t <= 132000; t += 2000)
    CHECK(observe(t).contains("minutes_left"));
  CHECK(observe(134000).value("minutes_left").toInt() == 60);
  CHECK(!observe(136000, 0, true).contains("minutes_left"));
  CHECK(!observe(138000).contains("minutes_left"));
  observe(143000);
  CHECK(!observe(160000).contains("minutes_left"));
  observe(165000);
  row["status"] = "Charging";
  CHECK(!observe(170000).contains("minutes_left"));
  row["status"] = "Discharging";
  row["power_W"] = 0;
  CHECK(!observe(171000).contains("minutes_left"));
  row["power_W"] = -18.;
  row.remove("now_Wh");
  row["percent"] = 50;
  observe(172000);
  observe(177000);
  CHECK(observe(182000).value("minutes_left").toInt() == 120);
  row["power_W"] = 12.;
  CHECK(!observe(184000).contains("minutes_left"));

  // New days, restarts and replacement packs must not duplicate or merge records.
  row["full_Wh"] = 70.;
  observe(186000);
  CHECK(monitor.history().size() == 1);
  CHECK(monitor.history().first().toMap().value("wh").toDouble() == 72.);
  observe(188000, 4);
  CHECK(monitor.history().size() == 2);
  Battery::Monitor restart;
  // Simulate a fresh transport sample, before the GUI strips the private key.
  sample["batteries"] = QVariantMap{{"BAT0", row}};
  CHECK(restart.observe(sample, 189000, today.addDays(4)));
  CHECK(restart.history() == monitor.history());
  row["pack_id"] = "replacement";
  row["full_Wh"] = 91.;
  CHECK(observe(191000, 5).value("health_pct").toDouble() == 100.);
  CHECK(monitor.history().size() == 1);
  CHECK(monitor.history().first().toMap().value("wh").toDouble() == 91.);
  row["pack_id"] = "fixture-pack";
  row["full_Wh"] = 0.;
  observe(192000, 5);
  CHECK(monitor.history().isEmpty());
  row["full_Wh"] = 69.;
  observe(194000, 5);
  CHECK(monitor.history().size() == 3);
  observe(196000, 365);
  CHECK(monitor.history().size() == 3);
  CHECK(monitor.history().first().toMap().value("date").toString() == "2026-02-05");
  row["full_design_Wh"] = 99.;
  observe(198000, 366);
  CHECK(monitor.history().size() == 1);
  sample.clear();
  CHECK(monitor.observe(sample, 199000, today.addDays(366)));
  CHECK(monitor.history().isEmpty());
  row.remove("full_design_Wh");
  row["minutes_left"] = 999;
  auto fullOnly = observe(200000, 366);
  CHECK(!fullOnly.contains("health_pct") && !fullOnly.contains("minutes_left"));
  CHECK(monitor.history().first().toMap().value("wh").toDouble() == 69.);
  observe(202000, 367);
  CHECK(monitor.history().size() == 2);
  for (const auto &key : QSettings().allKeys())
    CHECK(!key.contains("fixture") && !key.contains("replacement"));
  std::puts("Battery runtime, cadence, reset, capacity, history, retention and identity checks passed.");
  return 0;
}
