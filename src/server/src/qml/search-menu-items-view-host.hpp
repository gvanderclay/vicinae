#pragma once

#include <QFutureWatcher>

#include "fuzzy/fuzzy-searchable.hpp"
#include "mono-list-view-host.hpp"
#include "services/menu-items/macos-menu-item-service.hpp"

template <> struct fuzzy::FuzzySearchable<macos::MenuItem> {
  static fuzzy::Match score(const macos::MenuItem &item, const fuzzy::Query &query) {
    return fuzzy::scoreWeighted({{item.title().toStdString(), 1.0}, {item.path().toStdString(), 0.4}}, query);
  }
};

class SearchMenuItemsViewHost : public MonoListViewHost<macos::MenuItem> {
  Q_OBJECT

protected:
  QString displayTitle(const macos::MenuItem &item) const override;
  QString displaySubtitle(const macos::MenuItem &item) const override;
  std::optional<ImageURL> displayIcon(const macos::MenuItem &item) const override;
  AccessoryList displayAccessories(const macos::MenuItem &item) const override;
  std::unique_ptr<ActionPanelState> buildActionPanel(const macos::MenuItem &item) const override;

private:
  void onMount() override;
  void handleSnapshot();

  QFutureWatcher<std::expected<std::vector<macos::MenuItem>, QString>> m_watcher;
};
