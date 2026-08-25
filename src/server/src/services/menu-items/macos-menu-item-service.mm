#include <memory>
#include <optional>
#include <utility>

#include <QCoreApplication>

#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>

#include "macos-menu-item-service.hpp"

namespace macos {
namespace {

constexpr int MAX_MENU_DEPTH = 20;
constexpr float AX_MESSAGE_TIMEOUT_SECONDS = 1.0F;

struct RetainedElement {
  explicit RetainedElement(AXUIElementRef value) : value(value) { CFRetain(value); }
  ~RetainedElement() { CFRelease(value); }

  AXUIElementRef value;
};

bool isMissingAttribute(AXError error) {
  return error == kAXErrorAttributeUnsupported || error == kAXErrorNoValue;
}

std::expected<QString, AXError> copyString(AXUIElementRef element, CFStringRef attribute) {
  CFTypeRef value = nullptr;
  AXError const error = AXUIElementCopyAttributeValue(element, attribute, &value);
  if (error != kAXErrorSuccess) {
    if (value) CFRelease(value);
    if (isMissingAttribute(error)) return QString{};
    return std::unexpected(error);
  }
  if (!value) return QString{};

  QString result;
  if (CFGetTypeID(value) == CFStringGetTypeID()) {
    result = QString::fromCFString(static_cast<CFStringRef>(value));
  }
  CFRelease(value);
  return result;
}

std::expected<std::optional<bool>, AXError> copyBool(AXUIElementRef element, CFStringRef attribute) {
  CFTypeRef value = nullptr;
  AXError const error = AXUIElementCopyAttributeValue(element, attribute, &value);
  if (error != kAXErrorSuccess) {
    if (value) CFRelease(value);
    if (isMissingAttribute(error)) return std::optional<bool>{};
    return std::unexpected(error);
  }
  if (!value) return std::optional<bool>{};

  std::optional<bool> result;
  if (CFGetTypeID(value) == CFBooleanGetTypeID()) {
    result = CFBooleanGetValue(static_cast<CFBooleanRef>(value));
  }
  CFRelease(value);
  return result;
}

std::expected<std::optional<CFIndex>, AXError> copyNumber(AXUIElementRef element, CFStringRef attribute) {
  CFTypeRef value = nullptr;
  AXError const error = AXUIElementCopyAttributeValue(element, attribute, &value);
  if (error != kAXErrorSuccess) {
    if (value) CFRelease(value);
    if (isMissingAttribute(error)) return std::optional<CFIndex>{};
    return std::unexpected(error);
  }
  if (!value) return std::optional<CFIndex>{};

  std::optional<CFIndex> result;
  if (CFGetTypeID(value) == CFNumberGetTypeID()) {
    CFIndex number = 0;
    if (CFNumberGetValue(static_cast<CFNumberRef>(value), kCFNumberCFIndexType, &number)) { result = number; }
  }
  CFRelease(value);
  return result;
}

std::expected<bool, AXError> hasRole(AXUIElementRef element, CFStringRef expectedRole) {
  auto role = copyString(element, kAXRoleAttribute);
  if (!role) return std::unexpected(role.error());
  return QString::fromCFString(expectedRole) == *role;
}

std::expected<bool, AXError> supportsPress(AXUIElementRef element) {
  CFArrayRef actions = nullptr;
  AXError const error = AXUIElementCopyActionNames(element, &actions);
  if (error != kAXErrorSuccess) {
    if (actions) CFRelease(actions);
    return std::unexpected(error);
  }
  if (!actions) return false;

  bool supported = false;
  for (CFIndex i = 0; i < CFArrayGetCount(actions); ++i) {
    if (CFEqual(CFArrayGetValueAtIndex(actions, i), kAXPressAction)) {
      supported = true;
      break;
    }
  }
  CFRelease(actions);
  return supported;
}

QString shortcutGlyph(CFIndex glyph) {
  if (glyph >= kMenuF1Glyph && glyph <= kMenuF12Glyph) {
    return QStringLiteral("F%1").arg(glyph - kMenuF1Glyph + 1);
  }
  if (glyph >= kMenuF13Glyph && glyph <= kMenuF15Glyph) {
    return QStringLiteral("F%1").arg(glyph - kMenuF13Glyph + 13);
  }
  if (glyph >= kMenuF16Glyph && glyph <= kMenuF19Glyph) {
    return QStringLiteral("F%1").arg(glyph - kMenuF16Glyph + 16);
  }

  switch (glyph) {
  case kMenuTabRightGlyph:
    return QStringLiteral("⇥");
  case kMenuTabLeftGlyph:
    return QStringLiteral("⇤");
  case kMenuEnterGlyph:
    return QStringLiteral("⌤");
  case kMenuSpaceGlyph:
    return QStringLiteral("Space");
  case kMenuDeleteRightGlyph:
    return QStringLiteral("⌦");
  case kMenuReturnGlyph:
  case kMenuReturnR2LGlyph:
  case kMenuNonmarkingReturnGlyph:
    return QStringLiteral("↩");
  case kMenuDeleteLeftGlyph:
    return QStringLiteral("⌫");
  case kMenuEscapeGlyph:
    return QStringLiteral("⎋");
  case kMenuClearGlyph:
    return QStringLiteral("⌧");
  case kMenuPageUpGlyph:
    return QStringLiteral("⇞");
  case kMenuCapsLockGlyph:
    return QStringLiteral("⇪");
  case kMenuLeftArrowGlyph:
    return QStringLiteral("←");
  case kMenuRightArrowGlyph:
    return QStringLiteral("→");
  case kMenuNorthwestArrowGlyph:
    return QStringLiteral("↖");
  case kMenuUpArrowGlyph:
    return QStringLiteral("↑");
  case kMenuSoutheastArrowGlyph:
    return QStringLiteral("↘");
  case kMenuDownArrowGlyph:
    return QStringLiteral("↓");
  case kMenuPageDownGlyph:
    return QStringLiteral("⇟");
  case kMenuPowerGlyph:
    return QStringLiteral("⏻");
  case kMenuEjectGlyph:
    return QStringLiteral("⏏");
  default:
    return {};
  }
}

QString shortcutFor(AXUIElementRef element) {
  QString key;
  if (auto glyph = copyNumber(element, kAXMenuItemCmdGlyphAttribute); glyph && *glyph) {
    key = shortcutGlyph(**glyph);
  }
  if (key.isEmpty()) key = copyString(element, kAXMenuItemCmdCharAttribute).value_or(QString{});
  if (key.isEmpty()) return {};

  CFIndex const modifiers =
      copyNumber(element, kAXMenuItemCmdModifiersAttribute).value_or(std::optional<CFIndex>{}).value_or(0);
  QString shortcut;
  if (modifiers & kAXMenuItemModifierControl) shortcut += QStringLiteral("⌃");
  if (modifiers & kAXMenuItemModifierOption) shortcut += QStringLiteral("⌥");
  if (modifiers & kAXMenuItemModifierShift) shortcut += QStringLiteral("⇧");
  if (!(modifiers & kAXMenuItemModifierNoCommand)) shortcut += QStringLiteral("⌘");
  return shortcut + key.toUpper();
}

QString appendPath(const QString &path, const QString &title) {
  if (path.isEmpty()) return title;
  return path + QStringLiteral(" → ") + title;
}

std::optional<AXError> collectItems(AXUIElementRef element, const QString &ancestorPath, int depth,
                                    std::vector<MenuItem> &items) {
  if (depth > MAX_MENU_DEPTH) return std::nullopt;

  if (AXError const error = AXUIElementSetMessagingTimeout(element, AX_MESSAGE_TIMEOUT_SECONDS);
      error != kAXErrorSuccess) {
    return error;
  }

  CFTypeRef rawChildren = nullptr;
  CFArrayRef children = nullptr;
  AXError const childrenError = AXUIElementCopyAttributeValue(element, kAXChildrenAttribute, &rawChildren);
  if (childrenError == kAXErrorSuccess && rawChildren) {
    if (CFGetTypeID(rawChildren) == CFArrayGetTypeID()) {
      children = static_cast<CFArrayRef>(rawChildren);
    } else {
      CFRelease(rawChildren);
      return kAXErrorFailure;
    }
  } else if (childrenError != kAXErrorSuccess) {
    if (rawChildren) CFRelease(rawChildren);
    if (!isMissingAttribute(childrenError)) return childrenError;
  }

  auto isMenuBarItem = hasRole(element, kAXMenuBarItemRole);
  auto isMenuItem = hasRole(element, kAXMenuItemRole);
  if (!isMenuBarItem || !isMenuItem) {
    if (children) CFRelease(children);
    return !isMenuBarItem ? isMenuBarItem.error() : isMenuItem.error();
  }

  QString title;
  if (*isMenuBarItem || *isMenuItem) {
    auto value = copyString(element, kAXTitleAttribute);
    if (!value) {
      if (children) CFRelease(children);
      return value.error();
    }
    title = std::move(*value);
  }

  bool hasSubmenu = false;
  if (children) {
    for (CFIndex i = 0; i < CFArrayGetCount(children); ++i) {
      auto child = static_cast<AXUIElementRef>(CFArrayGetValueAtIndex(children, i));
      if (AXError const error = AXUIElementSetMessagingTimeout(child, AX_MESSAGE_TIMEOUT_SECONDS);
          error != kAXErrorSuccess) {
        CFRelease(children);
        return error;
      }
      auto childIsMenu = hasRole(child, kAXMenuRole);
      if (!childIsMenu) {
        CFRelease(children);
        return childIsMenu.error();
      }
      if (*childIsMenu) {
        hasSubmenu = true;
        break;
      }
    }
  }

  if (*isMenuItem && !title.isEmpty() && !hasSubmenu) {
    auto canPress = supportsPress(element);
    if (!canPress) {
      if (children) CFRelease(children);
      return canPress.error();
    }
    if (*canPress) {
      auto enabled = copyBool(element, kAXEnabledAttribute);
      if (!enabled) {
        if (children) CFRelease(children);
        return enabled.error();
      }

      auto retained = std::make_shared<RetainedElement>(element);
      items.emplace_back(
          title, appendPath(ancestorPath, title), shortcutFor(element), enabled->value_or(true),
          !copyString(element, kAXMenuItemMarkCharAttribute).value_or(QString{}).isEmpty(), [retained]() {
            switch (AXUIElementPerformAction(retained->value, kAXPressAction)) {
            case kAXErrorSuccess:
              return MenuItemInvocationResult::Success;
            case kAXErrorCannotComplete:
              return MenuItemInvocationResult::Indeterminate;
            default:
              return MenuItemInvocationResult::Failure;
            }
          });
    }
  }

  QString childPath = ancestorPath;
  if ((*isMenuBarItem || (*isMenuItem && hasSubmenu)) && !title.isEmpty()) {
    childPath = appendPath(ancestorPath, title);
  }

  if (children) {
    for (CFIndex i = 0; i < CFArrayGetCount(children); ++i) {
      auto child = static_cast<AXUIElementRef>(CFArrayGetValueAtIndex(children, i));
      if (auto error = collectItems(child, childPath, depth + 1, items)) {
        CFRelease(children);
        return error;
      }
    }
    CFRelease(children);
  }

  return std::nullopt;
}

} // namespace

MenuItem::MenuItem(QString title, QString path, QString shortcut, bool enabled, bool checked,
                   std::function<MenuItemInvocationResult()> invoke)
    : m_title(std::move(title)), m_path(std::move(path)), m_shortcut(std::move(shortcut)), m_enabled(enabled),
      m_checked(checked), m_invoke(std::move(invoke)) {}

MenuItemInvocationResult MenuItem::invoke() const {
  if (!m_enabled || !m_invoke) return MenuItemInvocationResult::Failure;
  return m_invoke();
}

std::expected<MenuTarget, QString> MenuItemService::target() const {
  @autoreleasepool {
    NSRunningApplication *const application = [[NSWorkspace sharedWorkspace] menuBarOwningApplication];
    if (!application || application.terminated || application.processIdentifier <= 0 ||
        application.processIdentifier == NSProcessInfo.processInfo.processIdentifier) {
      return std::unexpected(
          QCoreApplication::translate("MenuItemService", "Unable to identify the active application"));
    }

    return MenuTarget{.processId = application.processIdentifier,
                      .applicationName = QString::fromNSString(application.localizedName)};
  }
}

std::expected<std::vector<MenuItem>, QString> MenuItemService::snapshot(const MenuTarget &target) const {
  if (!AXIsProcessTrusted()) {
    return std::unexpected(
        QCoreApplication::translate("MenuItemService", "Accessibility permission is required"));
  }

  @autoreleasepool {
    AXUIElementRef appElement = AXUIElementCreateApplication(target.processId);
    AXUIElementSetMessagingTimeout(appElement, AX_MESSAGE_TIMEOUT_SECONDS);

    CFTypeRef rawMenuBar = nullptr;
    AXError const error = AXUIElementCopyAttributeValue(appElement, kAXMenuBarAttribute, &rawMenuBar);
    CFRelease(appElement);

    if (error != kAXErrorSuccess || !rawMenuBar || CFGetTypeID(rawMenuBar) != AXUIElementGetTypeID()) {
      if (rawMenuBar) CFRelease(rawMenuBar);
      return std::unexpected(
          QCoreApplication::translate("MenuItemService", "The active application did not expose a menu bar"));
    }

    std::vector<MenuItem> items;
    auto traversalError = collectItems(static_cast<AXUIElementRef>(rawMenuBar), {}, 0, items);
    CFRelease(rawMenuBar);

    if (traversalError) {
      return std::unexpected(
          QCoreApplication::translate("MenuItemService", "Failed to read the active application's menu"));
    }

    if (items.empty()) {
      return std::unexpected(QCoreApplication::translate(
          "MenuItemService", "The active application did not expose any menu items"));
    }

    return items;
  }
}

} // namespace macos
