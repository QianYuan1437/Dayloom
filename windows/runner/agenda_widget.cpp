#include "agenda_widget.h"

#include <windows.h>
#include <windowsx.h>
#include <shellscalingapi.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <winrt/base.h>

#include <algorithm>
#include <cmath>
#include <functional>
#include <memory>
#include <string>
#include <vector>

using std::min;
using std::max;
#include <gdiplus.h>

namespace dayloom {
namespace {
using namespace Gdiplus;
using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Channel = flutter::MethodChannel<EncodableValue>;

constexpr wchar_t kClass[] = L"DayloomAgendaWidget";
constexpr float kHeader = 86;
enum Action { kNone, kMove, kSize, kToday, kAdd, kUnpin, kPrev, kNext, kRows };
struct Item {
  std::string id;
  int64_t modified;
  std::wstring title, time;
  DWORD color;
};

const EncodableValue& value(const EncodableMap& data, const char* name) {
  static const EncodableValue empty;
  const auto it = data.find(EncodableValue(name));
  return it == data.end() ? empty : it->second;
}

std::wstring text(const EncodableMap& data, const char* name) {
  const auto* utf8 = std::get_if<std::string>(&value(data, name));
  return utf8 ? std::wstring(winrt::to_hstring(*utf8)) : L"";
}

DWORD rgb(const EncodableMap& data, const char* key) {
  return 0xff000000u | static_cast<DWORD>(value(data, key).TryGetLongValue().value_or(0x146b59));
}

std::wstring dateName(const std::wstring& iso) {
  SYSTEMTIME day{};
  if (swscanf_s(iso.c_str(), L"%hu-%hu-%hu", &day.wYear, &day.wMonth, &day.wDay) != 3)
    return iso;
  FILETIME time{};
  if (!SystemTimeToFileTime(&day, &time) || !FileTimeToSystemTime(&time, &day))
    return iso;
  return std::to_wstring(day.wMonth) + L"月" + std::to_wstring(day.wDay) +
         L"日  周" + L"日一二三四五六"[day.wDayOfWeek];
}

struct Model {
  bool dark, week, locked;
  float fontSize;
  DWORD textColor;
  DWORD accent;
  int opacity;
  std::wstring today;
  std::vector<Item> items;
  explicit Model(const EncodableMap& data) {
    const auto* mode = std::get_if<bool>(&value(data, "dark"));
    dark = mode && *mode;
    const auto* lock = std::get_if<bool>(&value(data, "locked"));
    locked = lock && *lock;
    fontSize = static_cast<float>(std::clamp<int64_t>(
        value(data, "fontSize").TryGetLongValue().value_or(15), 12, 22));
    textColor = static_cast<DWORD>(value(data, "textColor").TryGetLongValue().value_or(0));
    week = value(data, "days").TryGetLongValue() == 7;
    accent = rgb(data, "accent");
    opacity = static_cast<int>(std::clamp<int64_t>(
        value(data, "opacity").TryGetLongValue().value_or(78), 0, 100));
    const auto iso = text(data, "today");
    today = dateName(iso);
    const auto* list = std::get_if<EncodableList>(&value(data, "items"));
    if (!list) return;
    items.reserve(list->size());
    for (const auto& row : *list) {
      const auto* map = std::get_if<EncodableMap>(&row);
      if (!map) continue;
      const auto* id = std::get_if<std::string>(&value(*map, "id"));
      const auto modified = value(*map, "modified").TryGetLongValue();
      if (!id || !modified) continue;
      auto time = text(*map, "time");
      if (week) {
        const auto day = text(*map, "day");
        time = (day == iso ? L"今天" : dateName(day)) + L"   " + time;
      }
      items.push_back({*id, *modified, text(*map, "title"), time, rgb(*map, "color")});
    }
  }
};

struct Layout {
  float w, h, rowHeight;
  bool locked;
  int rows, pages, page;
  Layout(const Model& model, float width, float height, int requested)
      : w(width), h(height), rowHeight(55 + 3 * (model.fontSize - 15)), locked(model.locked) {
    rows = max(1, static_cast<int>((h - kHeader - 34) / rowHeight));
    pages = max(1, (static_cast<int>(model.items.size()) + rows - 1) / rows);
    page = std::clamp(requested, 0, pages - 1);
  }

  int hit(float x, float y, size_t count) const {
    if (x < 0 || y < 0 || x >= w || y >= h) return kNone;
    if (!locked && x > w - 26 && y > h - 26) return kSize;
    if (y < kHeader) {
      if (y > 14 && y < 64) {
        if (x >= w - 48) return kUnpin;
        if (x >= w - 92) return kAdd;
        if (x < 69) return kToday;
      }
      return locked ? kNone : kMove;
    }
    const int row = static_cast<int>((y - kHeader) / rowHeight);
    const int index = page * rows + row;
    if (row < rows && static_cast<size_t>(index) < count)
      return kRows + index * 2 + (x < 52 ? 0 : 1);
    if (pages > 1 && y > h - 35) {
      if (page > 0 && x > w / 2 - 67 && x < w / 2 - 25) return kPrev;
      if (page + 1 < pages && x < w / 2 + 67 && x > w / 2 + 25) return kNext;
    }
    return locked ? kNone : kMove;
  }
};

Color mix(DWORD bg, DWORD fg, int percent) {
  auto channel = [=](int shift) {
    return static_cast<BYTE>((((bg >> shift) & 255) * (100 - percent) +
                              ((fg >> shift) & 255) * percent) / 100);
  };
  return Color(channel(16), channel(8), channel(0));
}

// Draw onto premultiplied pixels so opacity applies only to the card, never to type.
class Canvas {
 public:
  explicit Canvas(Graphics& graphics) : g(graphics) {
    g.SetSmoothingMode(SmoothingModeAntiAlias);
    g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
  }
  void label(const std::wstring& str, float size, bool bold, Color color,
             float x, float y, float w, float h, bool center = false) {
    Font font(L"Microsoft YaHei UI", size, bold ? FontStyleBold : FontStyleRegular, UnitPixel);
    Font fallback(L"Segoe UI", size, bold ? FontStyleBold : FontStyleRegular, UnitPixel);
    SolidBrush ink(color);
    StringFormat format;
    format.SetFormatFlags(StringFormatFlagsNoWrap);
    format.SetLineAlignment(StringAlignmentCenter);
    if (center) format.SetAlignment(StringAlignmentCenter);
    format.SetTrimming(StringTrimmingEllipsisCharacter);
    g.DrawString(str.c_str(), -1, font.GetLastStatus() == Ok ? &font : &fallback,
                 RectF(x, y, w, h), &format, &ink);
  }
  void box(float x, float y, float w, float h, float radius, Color color) {
    const float d = radius * 2;
    GraphicsPath path;
    path.AddArc(x, y, d, d, 180, 90);
    path.AddArc(x + w - d, y, d, d, 270, 90);
    path.AddArc(x + w - d, y + h - d, d, d, 0, 90);
    path.AddArc(x, y + h - d, d, d, 90, 90);
    path.CloseFigure();
    SolidBrush fill(color);
    g.FillPath(&fill, &path);
  }
  void line(float x, float y, float dx, float dy, Color color, float width = 1.6f) {
    Pen pen(color, width);
    pen.SetLineCap(LineCapRound, LineCapRound, DashCapRound);
    g.DrawLine(&pen, x, y, x + dx, y + dy);
  }
  void render(const Model& data, const Layout& l, int hover) {
    const float w = l.w, h = l.h;
    const DWORD base = data.dark ? 0x13221f : 0xf6fbf9;
    const Color ink(data.textColor ? data.textColor : (data.dark ? 0xfff2faf7 : 0xff142823));
    const Color muted(data.textColor ? data.textColor : (data.dark ? 0xffb7cac4 : 0xff495d58));
    const float size = data.fontSize;
    const float detail = size * 0.8f;
    const float heading = min(size + 4, min(23.f, (w - 174) / 4.4f));
    const Color accent = mix(data.accent, data.dark ? 0xffffff : 0x000000, data.dark ? 57 : 12);
    const Color tint = mix(base, accent.GetValue(), data.dark ? 20 : 12);
    const Color contrast(data.dark ? 0xff102720 : 0xffffffff);
    const Color stroke(36, ink.GetR(), ink.GetG(), ink.GetB());
    const Color over(30, accent.GetR(), accent.GetG(), accent.GetB());
    if (data.opacity) {
      box(0, 0, w, h, 24, Color((static_cast<DWORD>(data.opacity * 255 / 100) << 24) | base));
    } else {
      // A layered window passes fully clear pixels to Explorer. Keep a one-alpha
      // hit surface only on controls, including the center of each hollow circle.
      const Color hit(1, 0, 0, 0);
      if (!data.locked) {
        box(12, 10, w - 24, 60, 12, hit);
        box(w - 26, h - 26, 26, 26, 6, hit);
      } else {
        box(w - 46, 26, 32, 32, 12, hit);
      }
      if (l.pages > 1) box(w / 2 - 68, h - 35, 136, 34, 10, hit);
    }

    box(18, 18, 48, 48, 15, hover == kToday ? accent : tint);
    const Color icon = hover == kToday ? contrast : accent;
    // Small calendar with binding tabs and a check mark.
    Pen outline(icon, 1.8f);
    g.DrawRectangle(&outline, 31.f, 33.f, 22.f, 20.f);
    line(31, 39, 22, 0, icon);
    for (float x : {37.f, 47.f}) line(x, 30, 0, 6, icon, 2);
    line(38, 46, 3, 3, icon);
    line(41, 49, 6, -6, icon);
    label(data.today, min(15.f, detail + 1), false, muted, 77, 12, w - 170, 25);
    label(data.week ? L"七日待办" : L"今日待办", heading, true, ink, 76, 34, w - 168, 36);
    const float badgeX = 82 + 4.4f * heading;
    if (badgeX + 40 < w - 92) {
      const size_t count = data.items.size();
      const float badge = count < 10 ? 22.f : count < 100 ? 30.f : 38.f;
      box(badgeX, 42, badge, 21, 10, tint);
      label(count > 99 ? L"99+" : std::to_wstring(count), 12, true, accent, badgeX, 42, badge, 21, true);
    }
    box(w - 87, 24, 36, 36, 13, hover == kAdd ? mix(base, accent.GetValue(), 75) : accent);
    line(w - 76, 42, 14, 0, contrast, 2);
    line(w - 69, 35, 0, 14, contrast, 2);
    if (hover == kUnpin) box(w - 46, 26, 32, 32, 12, over);
    line(w - 35, 37, 10, 10, muted);
    line(w - 35, 47, 10, -10, muted);
    line(20, 77, w - 40, 0, stroke, 1);

    if (data.items.empty()) {
      const float y = (h + kHeader) / 2 - 12;
      box(w / 2 - 21, y - 42, 42, 42, 20, tint);
      line(w / 2 - 9, y - 21, 6, 6, accent, 2.6f);
      line(w / 2 - 3, y - 15, 12, -12, accent, 2.6f);
      label(L"暂无待办", size + 1, true, ink, 15, y + 3, w - 30, 35, true);
      label(L"点击右上角的 ＋ 添加日程", min(16.f, detail + 1), false, muted, 15, y + 38, w - 30, 26, true);
    }
    for (int i = 0; i < l.rows; ++i) {
      const int index = l.page * l.rows + i;
      if (static_cast<size_t>(index) >= data.items.size()) break;
      const auto& item = data.items[index];
      const float y = kHeader + i * l.rowHeight;
      const float cy = y + l.rowHeight / 2;
      const int action = kRows + index * 2;
      const bool hot = hover == action || hover == action + 1;
      if (hot || !data.opacity)
        box(11, y + 1, w - 22, l.rowHeight - 2, 14, hot ? over : Color(1, 0, 0, 0));
      const Color category = mix(item.color, data.dark ? 0xffffff : 0x000000, data.dark ? 25 : 3);
      Pen pen(category, 2);
      g.DrawEllipse(&pen, 24.f, cy - 9, 18.f, 18.f);
      if (hover == action) {
        line(28, cy, 4, 4, category, 2);
        line(32, cy + 4, 7, -8, category, 2);
      }
      label(item.title, size, true, ink, 53, y + 4, w - 75, size * 1.6f);
      label(item.time, detail, false, muted, 53, y + 4 + size * 1.6f, w - 75, detail * 1.65f);
    }
    if (l.pages > 1) {
      label(std::to_wstring(l.page + 1) + L" / " + std::to_wstring(l.pages),
            min(detail, 15.f), true, muted, w / 2 - 35, h - 34, 70, 26, true);
      for (int side : {-1, 1}) {
        const bool enabled = side < 0 ? l.page > 0 : l.page + 1 < l.pages;
        const bool hot = hover == (side < 0 ? kPrev : kNext);
        const float x = w / 2 + side * 46.f;
        if (hot) box(x - 14, h - 35, 28, 28, 12, over);
        const Color color = enabled ? accent : Color(75, muted.GetR(), muted.GetG(), muted.GetB());
        line(x + side * 2, h - 21, side * -4.f, 4, color);
        line(x + side * 2, h - 21, side * -4.f, -4, color);
      }
    }
    if (data.locked) return;
    for (float d : {4.f, 9.f}) line(w - 13 - d, h - 13, d, -d, hover == kSize ? accent : muted, 1.35f);
  }
 private:
  Graphics& g;
};


// Keep a separate location for portable installs. Only geometry is persisted.
struct Bounds {
  LONG x, y, width, height;
};
std::wstring placementKey() {
  wchar_t path[32768]{};
  GetModuleFileNameW(nullptr, path, ARRAYSIZE(path));
  return L"Software\\Dayloom\\Agenda\\" +
         std::to_wstring(std::hash<std::wstring>{}(path));
}
RECT workArea(HMONITOR monitor) {
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  GetMonitorInfoW(monitor, &info);
  return info.rcWork;
}
int dpiFor(HMONITOR monitor) {
  UINT x = 96, y = 96;
  if (FAILED(GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &x, &y))) return 96;
  return static_cast<int>(x);
}

class Widget {
 public:
  explicit Widget(flutter::BinaryMessenger* messenger)
      : channel_(messenger, "dayloom/widget", &flutter::StandardMethodCodec::GetInstance()) {}
  ~Widget() {
    close();
    if (gdiplus_) GdiplusShutdown(gdiplus_);
  }
  bool pinned() const { return hwnd_ != nullptr; }

  void close() {
    if (hwnd_) DestroyWindow(hwnd_);
    data_.reset();
    page_ = 0;
    pressed_ = hover_ = kNone;
    tracking_ = false;
  }

  bool update(const EncodableMap& args) {
    const bool* enabled = std::get_if<bool>(&value(args, "enabled"));
    if (!enabled || !*enabled) {
      close();
      return true;
    }
    auto next = std::make_unique<Model>(args);
    if (data_ && (next->today != data_->today || next->week != data_->week)) page_ = 0;
    if (pressed_ >= kRows) pressed_ = kNone; // Don't complete a row moved by a sync.
    if (next->locked && (pressed_ == kMove || pressed_ == kSize)) {
      pressed_ = kNone;
      if (hwnd_ && GetCapture() == hwnd_) ReleaseCapture();
    }
    data_ = std::move(next);
    // Use the actual height and DPI of the resized card. An ordinary refresh
    // (including a sync echo or a theme change) preserves the user's page.
    const auto* reveal = std::get_if<std::string>(&value(args, "revealId"));
    if (hwnd_ && reveal) {
      const auto& items = data_->items;
      const auto found = std::find_if(items.begin(), items.end(),
          [&](const Item& item) { return item.id == *reveal; });
      if (found != items.end()) {
        page_ = static_cast<int>(found - items.begin()) / layout().rows;
        hover_ = kNone;
      }
    }
    if (!hwnd_) {
      if (!gdiplus_) {
        GdiplusStartupInput input;
        if (GdiplusStartup(&gdiplus_, &input, nullptr) != Ok) return false;
      }
      WNDCLASSW wc{};
      wc.hInstance = GetModuleHandleW(nullptr);
      wc.lpfnWndProc = procedure;
      wc.lpszClassName = kClass;
      if (!RegisterClassW(&wc) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return false;
      const auto bounds = placement(false);
      const auto hwnd = CreateWindowExW(WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_LAYERED,
          kClass, L"Dayloom · 待办", WS_POPUP, bounds.x, bounds.y, bounds.width,
          bounds.height, nullptr, nullptr, wc.hInstance, this);
      if (!hwnd) return false;
      if (!paint()) {
        close();
        return false;
      }
      pin();
      // Show Desktop and Explorer restarts can move a desktop shell host.
      SetTimer(hwnd_, 1, 250, nullptr);
      return true;
    }
    return paint();
  }

  void reset() {
    if (!hwnd_ || data_->locked) return;
    const auto b = placement(true);
    place(b);
    persist();
  }

 private:
  Channel channel_;
  HWND hwnd_ = nullptr;
  ULONG_PTR gdiplus_ = 0;
  int page_ = 0, hover_ = kNone, pressed_ = kNone, wheel_ = 0;
  bool tracking_ = false;
  POINT start_{};
  Bounds original_{};
  std::unique_ptr<Model> data_;

  Bounds placement(bool reset) const {
    Bounds saved{};
    DWORD bytes = sizeof(saved);
    const bool found = !reset && RegGetValueW(HKEY_CURRENT_USER, placementKey().c_str(),
        L"Bounds", RRF_RT_REG_BINARY, nullptr, &saved, &bytes) == ERROR_SUCCESS &&
        bytes == sizeof(saved) && saved.width >= 268 && saved.width <= 680 &&
        saved.height >= 232 && saved.height <= 880;
    const POINT pt = found ? POINT{saved.x, saved.y} : POINT{};
    const auto monitor = MonitorFromPoint(pt, MONITOR_DEFAULTTOPRIMARY);
    const auto work = workArea(monitor);
    const int dpi = dpiFor(monitor);
    auto scale = [dpi](LONG n) { return MulDiv(n, dpi, 96); };
    const LONG w = min<LONG>(scale(found ? saved.width : 360), work.right - work.left);
    const LONG h = min<LONG>(scale(found ? saved.height : 400), work.bottom - work.top);
    const LONG x = found ? saved.x : work.right - w - scale(32);
    const LONG y = found ? saved.y : work.top + scale(48);
    return {std::clamp(x, work.left, work.right - w),
            std::clamp(y, work.top, work.bottom - h), w, h};
  }

  void persist() const {
    auto b = bounds();
    const int dpi = static_cast<int>(GetDpiForWindow(hwnd_));
    b.width = MulDiv(b.width, 96, dpi);
    b.height = MulDiv(b.height, 96, dpi);
    RegSetKeyValueW(HKEY_CURRENT_USER, placementKey().c_str(), L"Bounds",
                    REG_BINARY, &b, sizeof(b));
  }

  Bounds bounds() const {
    RECT r{};
    GetWindowRect(hwnd_, &r);
    return {r.left, r.top, r.right - r.left, r.bottom - r.top};
  }

  // Explorer hosts icons either directly in Progman or in a WorkerW above
  // the wallpaper. Position *only our popup* above that surface. Do not
  // reparent across DPI contexts, touch Explorer styles or raise to topmost.
  void pin() {
    if (IsIconic(hwnd_)) ShowWindow(hwnd_, SW_SHOWNOACTIVATE);
    HWND shell = GetShellWindow();
    if (shell && !FindWindowExW(shell, nullptr, L"SHELLDLL_DefView", nullptr)) {
      HWND worker = nullptr;
      while ((worker = FindWindowExW(nullptr, worker, L"WorkerW", nullptr))) {
        if (IsWindowVisible(worker) && FindWindowExW(worker, nullptr, L"SHELLDLL_DefView", nullptr)) {
          shell = worker;
          break;
        }
      }
    }
    HWND above = shell ? GetWindow(shell, GW_HWNDPREV) : HWND_BOTTOM;
    if (above == hwnd_) {
      if (!IsWindowVisible(hwnd_)) {
        SetWindowPos(hwnd_, nullptr, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE |
                     SWP_NOACTIVATE | SWP_SHOWWINDOW | SWP_NOZORDER);
      }
      return;
    }
    if (!above || (above != HWND_BOTTOM && (GetWindowLongPtrW(above, GWL_EXSTYLE) & WS_EX_TOPMOST)))
      above = HWND_TOP;
    SetWindowPos(hwnd_, above, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE |
                 SWP_NOACTIVATE | SWP_SHOWWINDOW | SWP_NOOWNERZORDER);
  }

  float scale() const { return GetDpiForWindow(hwnd_) / 96.f; }
  Layout layout() const {
    const auto b = bounds();
    const float dpi = scale();
    return Layout(*data_, b.width / dpi, b.height / dpi, page_);
  }

  bool paint() {
    const auto b = bounds();
    if (b.width <= 0 || b.height <= 0) return false;
    BITMAPINFO info{};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = b.width;
    info.bmiHeader.biHeight = -b.height;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    void* pixels = nullptr;
    HDC dc = CreateCompatibleDC(nullptr);
    if (!dc) return false;
    HBITMAP surface = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &pixels, nullptr, 0);
    if (!surface) {
      DeleteDC(dc);
      return false;
    }
    const auto prev = SelectObject(dc, surface);
    {
      Bitmap image(b.width, b.height, b.width * 4, PixelFormat32bppPARGB,
                   static_cast<BYTE*>(pixels));
      Graphics g(&image);
      g.Clear(Color(0, 0, 0, 0));
      g.ScaleTransform(scale(), scale());
      const auto l = layout();
      page_ = l.page;
      Canvas(g).render(*data_, l, hover_);
    }
    POINT pos{b.x, b.y}, src{};
    SIZE size{b.width, b.height};
    BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    const bool ok = UpdateLayeredWindow(hwnd_, nullptr, &pos, &size, dc, &src,
                                        0, &blend, ULW_ALPHA) != FALSE;
    SelectObject(dc, prev);
    DeleteObject(surface);
    DeleteDC(dc);
    return ok;
  }

  void place(const Bounds& b) {
    const auto old = bounds();
    SetWindowPos(hwnd_, nullptr, b.x, b.y, b.width, b.height,
                 SWP_NOACTIVATE | SWP_NOZORDER);
    if (old.width != b.width || old.height != b.height) paint();
  }
  void drag() {
    POINT p{};
    GetCursorPos(&p);
    const auto work = workArea(MonitorFromPoint(p, MONITOR_DEFAULTTONEAREST));
    const LONG dx = p.x - start_.x, dy = p.y - start_.y;
    const auto dpi = static_cast<int>(GetDpiForWindow(hwnd_));
    auto b = bounds();
    if (pressed_ == kMove) {
      b.x = std::clamp(original_.x + dx, work.left, max(work.left, work.right - b.width));
      b.y = std::clamp(original_.y + dy, work.top, max(work.top, work.bottom - b.height));
    } else {
      b.width = min<LONG>(max(1L, work.right - b.x), std::clamp<LONG>(
          original_.width + dx, MulDiv(268, dpi, 96), MulDiv(680, dpi, 96)));
      b.height = min<LONG>(max(1L, work.bottom - b.y), std::clamp<LONG>(
          original_.height + dy, MulDiv(232, dpi, 96), MulDiv(880, dpi, 96)));
    }
    place(b);
  }

  void click(int action) {
    if (action >= kRows) {
      const auto& item = data_->items[(action - kRows) / 2];
      channel_.InvokeMethod((action - kRows) % 2 ? "open" : "complete",
          std::make_unique<EncodableValue>(EncodableMap{
            {EncodableValue("id"), EncodableValue(item.id)},
            {EncodableValue("modified"), EncodableValue(item.modified)}}));
    } else if (action == kPrev || action == kNext) {
      page_ += action == kPrev ? -1 : 1;
      hover_ = kNone;
      paint();
    } else if (action == kToday || action == kAdd || action == kUnpin) {
      channel_.InvokeMethod(action == kToday ? "today" :
                            action == kAdd ? "add" : "unpin", nullptr);
    }
  }

  static LRESULT CALLBACK procedure(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    Widget* self = reinterpret_cast<Widget*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (msg == WM_NCCREATE) {
      self = static_cast<Widget*>(reinterpret_cast<CREATESTRUCTW*>(lp)->lpCreateParams);
      self->hwnd_ = hwnd;
      SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    }
    if (self) {
      try {
        return self->message(msg, wp, lp);
      } catch (...) {
        return 0;
      }
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
  }

  LRESULT message(UINT msg, WPARAM wp, LPARAM lp) {
    switch (msg) {
      case WM_MOUSEACTIVATE: return MA_NOACTIVATE;
      case WM_ERASEBKGND: return 1;
      case WM_CLOSE: click(kUnpin); return 0;
      case WM_NCDESTROY: {
        const auto hwnd = hwnd_;
        hwnd_ = nullptr;
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
        return DefWindowProcW(hwnd, msg, wp, lp);
      }
      case WM_TIMER:
        if (wp == 1 && !pressed_) pin();
        return 0;
      case WM_DISPLAYCHANGE:
      case WM_SETTINGCHANGE:
        if (wp == SPI_SETWORKAREA || msg == WM_DISPLAYCHANGE) place(placement(false));
        break;
      case WM_DPICHANGED: {
        const RECT& r = *reinterpret_cast<RECT*>(lp);
        place({r.left, r.top, r.right - r.left, r.bottom - r.top});
        return 0;
      }
      case WM_MOUSELEAVE:
        tracking_ = false;
        hover_ = kNone;
        paint();
        return 0;
      case WM_MOUSEWHEEL:
        wheel_ += GET_WHEEL_DELTA_WPARAM(wp);
        if (abs(wheel_) >= WHEEL_DELTA) {
          click(wheel_ > 0 ? kPrev : kNext);
          wheel_ = 0;
        }
        return 0;
      case WM_LBUTTONDOWN:
      case WM_MOUSEMOVE:
      case WM_LBUTTONUP: {
        const auto hit = layout().hit(GET_X_LPARAM(lp) / scale(),
                                      GET_Y_LPARAM(lp) / scale(), data_->items.size());
        if (msg == WM_LBUTTONDOWN) {
          if (hit == kNone) return 0;
          pressed_ = hit;
          original_ = bounds();
          GetCursorPos(&start_);
          SetCapture(hwnd_);
        } else if (msg == WM_LBUTTONUP) {
          const int pressed = pressed_;
          pressed_ = kNone;
          if (GetCapture() == hwnd_) ReleaseCapture();
          if (pressed == kMove || pressed == kSize) persist();
          else if (hit == pressed) click(hit);
        } else if (pressed_ == kMove || pressed_ == kSize) {
          if (wp & MK_LBUTTON) drag();
          else pressed_ = kNone;
        } else {
          if (!tracking_) {
            TRACKMOUSEEVENT track{sizeof(track), TME_LEAVE, hwnd_, 0};
            tracking_ = TrackMouseEvent(&track) != FALSE;
          }
          SetCursor(LoadCursorW(nullptr, hit == kSize ? IDC_SIZENWSE :
              hit == kMove ? IDC_SIZEALL : hit == kNone ? IDC_ARROW : IDC_HAND));
          if (hit != hover_) {
            hover_ = hit;
            paint();
          }
        }
        return 0;
      }
      case WM_CAPTURECHANGED: pressed_ = kNone; return 0;
    }
    return DefWindowProcW(hwnd_, msg, wp, lp);
  }
};
}  // namespace

void RegisterAgendaWidget(flutter::BinaryMessenger* messenger) {
  auto widget = std::make_shared<Widget>(messenger);
  Channel channel(messenger, "dayloom/widget", &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler([widget](const auto& call, auto result) {
    try {
      if (call.method_name() == "update") {
        const auto* args = call.arguments();
        if (!args || !std::holds_alternative<EncodableMap>(*args) ||
            !widget->update(std::get<EncodableMap>(*args))) {
          result->Error("widget", "Cannot display desktop agenda");
          return;
        }
      } else if (call.method_name() == "resetPosition") {
        widget->reset();
      } else {
        result->NotImplemented();
        return;
      }
      result->Success(EncodableValue(EncodableMap{
          {EncodableValue("pinned"), EncodableValue(widget->pinned())}}));
    } catch (...) {
      result->Error("widget", "Desktop agenda unavailable");
    }
  });
}
}  // namespace dayloom
