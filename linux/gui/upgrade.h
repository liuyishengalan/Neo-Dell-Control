#pragma once
#include <QStringList>

namespace Updates {
struct InstalledPackage {
  QString version;
  bool configured = false;
  bool missing = false;
};
QString nativeVersion(const QString &target, const QString &version, const QString &revision);
QStringList packageQuery(const QString &target);
InstalledPackage parsePackage(const QString &target, int code, const QByteArray &output);
bool canRestore(const InstalledPackage &before, const InstalledPackage &after,
                const QString &original, const QString &requested, int exitCode);
} // namespace Updates
