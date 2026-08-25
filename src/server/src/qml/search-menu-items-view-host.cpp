#include <memory>
#include <utility>

#include <QtConcurrent>

#include "search-menu-items-view-host.hpp"
#include "builtin_icon.hpp"
#include "common/context.hpp"
#include "services/toast/toast-service.hpp"
#include "theme/colors.hpp"
#include "ui/action-pannel/action-panel-state.hpp"
#include "ui/action-pannel/action.hpp"

QString SearchMenuItemsViewHost::displayTitle(const macos::MenuItem &item) const { return item.title(); }

QString SearchMenuItemsViewHost::displaySubtitle(const macos::MenuItem &item) const { return item.path(); }

std::optional<ImageURL> SearchMenuItemsViewHost::displayIcon(const macos::MenuItem &) const {
  return ImageURL::builtin(BuiltinIcon::CommandSymbol).setBackgroundTint(SemanticColor::Blue);
}

AccessoryList SearchMenuItemsViewHost::displayAccessories(const macos::MenuItem &item) const {
  AccessoryList accessories;
  if (item.checked()) {
    accessories.emplace_back(
        ListAccessory{.tooltip = tr("Selected"), .icon = ImageURL::builtin(BuiltinIcon::Checkmark)});
  }
  if (!item.shortcut().isEmpty()) { accessories.emplace_back(ListAccessory{.text = item.shortcut()}); }
  if (!item.enabled()) { accessories.emplace_back(ListAccessory{.text = tr("Unavailable")}); }
  return accessories;
}

std::unique_ptr<ActionPanelState>
SearchMenuItemsViewHost::buildActionPanel(const macos::MenuItem &item) const {
  if (!item.enabled()) return nullptr;

  auto panel = std::make_unique<ListActionPanelState>();
  auto section = panel->createSection();
  auto invocationPending = std::make_shared<bool>(false);
  section->addAction(new StaticAction(
      tr("Perform Menu Action"), BuiltinIcon::EnterKey,
      [this, item, invocationPending](ApplicationContext *ctx) {
        if (std::exchange(*invocationPending, true)) return;

        using Result = macos::MenuItemInvocationResult;
        auto *watcher = new QFutureWatcher<Result>();
        ctx->navigation->setLoading(true, this);

        connect(watcher, &QFutureWatcher<Result>::finished, this, [this, ctx, watcher, invocationPending]() {
          ctx->navigation->setLoading(false, this);
          if (watcher->result() == Result::Failure) {
            *invocationPending = false;
            ctx->services->toastService()->failure(tr("Failed to perform menu action"));
            return;
          }

          ctx->navigation->closeWindow();
        });
        connect(watcher, &QFutureWatcher<Result>::finished, watcher, &QObject::deleteLater);
        watcher->setFuture(QtConcurrent::run([item] { return item.invoke(); }));
      }));
  return panel;
}

void SearchMenuItemsViewHost::onMount() {
  setSearchPlaceholderText(tr("Search menu items..."));

  auto target = macos::MenuItemService{}.target();
  if (!target) {
    context()->services->toastService()->failure(target.error());
    setItems({});
    return;
  }

  setNavigationTitle(target->applicationName);
  setLoading(true);
  connect(&m_watcher, &QFutureWatcherBase::finished, this, &SearchMenuItemsViewHost::handleSnapshot);
  m_watcher.setFuture(
      QtConcurrent::run([target = std::move(*target)] { return macos::MenuItemService{}.snapshot(target); }));
}

void SearchMenuItemsViewHost::handleSnapshot() {
  setLoading(false);
  auto items = m_watcher.result();
  if (!items) {
    context()->services->toastService()->failure(items.error());
    setItems({});
    return;
  }

  setItems(std::move(*items));
}
