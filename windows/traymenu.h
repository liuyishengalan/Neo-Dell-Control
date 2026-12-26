#pragma once

#include <QCursor>
#include <QGraphicsDropShadowEffect>
#include <QGuiApplication>
#include <QMenu>
#include <QPainter>
#include <QPointer>
#include <QStyleHints>
#include <QtCore/qt_windows.h>

// Keep QMenu in charge of sizing, focus, keyboard navigation and dismissal.
// Read the same colors and symbol font as the Quick window, even when hidden.
class TrayMenu final : public QMenu {
  QPointer<QObject> theme;

  QColor color(const char *name) const {
    return theme->property(name).value<QColor>();
  }

public:
  void showAtCursor() {
    popup(QCursor::pos());
    SetForegroundWindow(reinterpret_cast<HWND>(winId()));
  }

  void configure(QObject *window, QAction *open, QAction *restore, QAction *exit) {
    HIGHCONTRASTW contrast{sizeof(HIGHCONTRASTW)};
    if (SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(contrast), &contrast, 0) &&
        (contrast.dwFlags & HCF_HIGHCONTRASTON))
      return;

    theme = window;
    if (open) open->setData(QChar(0xE8A7));
    if (restore) restore->setData(QChar(0xE777));
    if (exit) exit->setData(QChar(0xE7E8));
    setWindowFlag(Qt::FramelessWindowHint);
    setWindowFlag(Qt::NoDropShadowWindowHint);
    setAttribute(Qt::WA_TranslucentBackground);
    QFont label = font();
    label.setFamilies({"Segoe UI", "Microsoft YaHei UI"});
    label.setPointSizeF(qMax(9.0, label.pointSizeF()));
    setFont(label);
    setMinimumWidth(160);
    setStyleSheet("QMenu { padding: 4px; border: none; background: transparent; }"
                  "QMenu::item { padding: 6px 19px 6px 31px; }"
                  "QMenu::separator { height: 7px; }");
    connect(QGuiApplication::styleHints(), &QStyleHints::colorSchemeChanged,
            this, [this] { update(); }, Qt::QueuedConnection);
  }

protected:
  void showEvent(QShowEvent *event) override {
    QMenu::showEvent(event);
    // The Windows 11 style adds a Qt shadow independently of the native
    // window shadow. It is clipped inside our transparent rounded corners.
    auto shadow = qobject_cast<QGraphicsDropShadowEffect *>(graphicsEffect());
    if (theme && shadow)
      shadow->setEnabled(false);
  }

  void paintEvent(QPaintEvent *event) override {
    if (!theme)
      return QMenu::paintEvent(event);

    QPainter p(this);
    p.setRenderHint(QPainter::Antialiasing);
    p.setPen(color("edge"));
    p.setBrush(color("surface"));
    p.drawRoundedRect(QRectF(rect()).adjusted(.5, .5, -.5, -.5), 9, 9);

    const auto family = theme->property("symbolFont").toString();
    QFont symbols(family.isEmpty() ? QStringLiteral("Segoe MDL2 Assets") : family);
    symbols.setPixelSize(13);
    for (auto action : actions()) {
      const QRect row = actionGeometry(action);
      if (row.isEmpty() || !action->isVisible())
        continue;
      if (action->isSeparator()) {
        p.fillRect(12, row.center().y(), width() - 24, 1, color("edge"));
        continue;
      }
      const bool selected = action == activeAction() && action->isEnabled();
      if (selected) {
        p.setPen(Qt::NoPen);
        p.setBrush(color("soft"));
        p.drawRoundedRect(row.adjusted(0, 1, 0, -1), 6, 6);
      }
      p.setPen(color(action->isEnabled() ? "accent" : "muted"));
      p.setFont(symbols);
      p.drawText(QRect(row.left(), row.top(), 30, row.height()),
                 Qt::AlignCenter, action->data().toString());
      if (action->menu())
        p.drawText(row.adjusted(0, 0, -7, 0), Qt::AlignRight | Qt::AlignVCenter, QChar(0xE76C));
      p.setFont(font());
      if (!selected && action->isEnabled())
        p.setPen(color("ink"));
      p.drawText(row.adjusted(31, 0, -8, 0), Qt::AlignLeft | Qt::AlignVCenter,
                 action->text());
    }
  }
};
