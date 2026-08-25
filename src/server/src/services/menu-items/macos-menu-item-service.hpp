#pragma once

#include <expected>
#include <functional>
#include <vector>

#include <QString>

namespace macos {

enum class MenuItemInvocationResult { Success, Indeterminate, Failure };

class MenuItem {
public:
  MenuItem(QString title, QString path, QString shortcut, bool enabled, bool checked,
           std::function<MenuItemInvocationResult()> invoke);

  const QString &title() const { return m_title; }
  const QString &path() const { return m_path; }
  const QString &shortcut() const { return m_shortcut; }
  bool enabled() const { return m_enabled; }
  bool checked() const { return m_checked; }
  MenuItemInvocationResult invoke() const;

private:
  QString m_title;
  QString m_path;
  QString m_shortcut;
  bool m_enabled;
  bool m_checked;
  std::function<MenuItemInvocationResult()> m_invoke;
};

struct MenuTarget {
  int processId;
  QString applicationName;
};

class MenuItemService {
public:
  std::expected<MenuTarget, QString> target() const;
  std::expected<std::vector<MenuItem>, QString> snapshot(const MenuTarget &target) const;
};

} // namespace macos
