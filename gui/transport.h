#pragma once
#include <QObject>
#include <QVariantMap>

// Both transports publish the same samples, state and command replies.
class Transport : public QObject {
  Q_OBJECT
public:
  static bool usesWebView2();
  static bool claimWindow(QObject *window);
  virtual void start() = 0;
  virtual void send(const QString &method, const QVariantMap &plan) = 0;
  static Transport *create(QObject *parent);
signals:
  void sample(QVariantMap data);
  void reply(QString method, QVariantMap data, QString error);
  void disconnected(QString error);
};
