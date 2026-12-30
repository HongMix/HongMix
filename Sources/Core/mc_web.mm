// Embedded Chromium (CEF) for Web Browser inputs. See mc_web.h.
// Built with -DMC_HAVE_CEF=1 when ThirdParty/cef is present (scripts/fetch-cef.sh); otherwise stubs.
#import <AppKit/AppKit.h>
#import <IOSurface/IOSurface.h>
#import <objc/runtime.h>
#include "mc_web.h"

#if MC_HAVE_CEF
#include <string>
#include <vector>
#include <set>
#include <mutex>
#include <atomic>
#include "include/cef_app.h"
#include "include/cef_version.h"
#include "include/cef_application_mac.h"
#include "include/cef_browser.h"
#include "include/cef_request_handler.h"
#include <deque>
#include <dispatch/dispatch.h>
#include "include/cef_client.h"
#include "include/cef_render_handler.h"
#include "include/cef_request_context.h"
#include "include/cef_values.h"
#include "include/cef_audio_handler.h"
#include "include/cef_life_span_handler.h"
#include "include/cef_load_handler.h"
#include "include/cef_parser.h"
#include "include/wrapper/cef_library_loader.h"
#include "mc_web_ipc.h"
#endif

// ---------------------------------------------------------------------------------------------
// NSApplication subclass (Info.plist NSPrincipalClass). CEF requires the app to implement
// CefAppProtocol so Chromium knows when -sendEvent: is on the stack.
#if MC_HAVE_CEF
@interface HongMixApplication : NSApplication <CefAppProtocol> {
@private
    BOOL handlingSendEvent_;
}
@end
@implementation HongMixApplication
- (BOOL)isHandlingSendEvent { return handlingSendEvent_; }
- (void)setHandlingSendEvent:(BOOL)handlingSendEvent { handlingSendEvent_ = handlingSendEvent; }
- (void)sendEvent:(NSEvent *)event {
    CefScopedSendingEvent sendingEventScoper;
    [super sendEvent:event];
}
@end
#else
@interface HongMixApplication : NSApplication
@end
@implementation HongMixApplication
@end
#endif

#if !MC_HAVE_CEF
// ---------------------------------------------------------------------------------------------
extern "C" {
int mc_web_available(void) { return 0; }
const char *mc_web_version(void) { return "내장 브라우저 엔진 없음"; }
int mc_web_init(void) { return 0; }
int mc_web_preload(void) { return 0; }
int mc_web_loaded(void) { return 0; }
void mc_web_shutdown(void) {}
void mc_web_set_out_of_process(int) {}
int mc_web_out_of_process(void) { return 0; }
mc_web *mc_web_open(const char *, int, int, int, int, int, mc_web_callbacks cb) {
    if (cb.on_closed) cb.on_closed(cb.user);
    return nullptr;
}
void mc_web_close(mc_web *) {}
void mc_web_navigate(mc_web *, const char *) {}
void mc_web_reload(mc_web *) {}
void mc_web_back(mc_web *) {}
void mc_web_forward(mc_web *) {}
void mc_web_set_fps(mc_web *, int) {}
void mc_web_eval_js(mc_web *, const char *) {}
void mc_web_mouse_move(mc_web *, int, int, int, int) {}
void mc_web_mouse_button(mc_web *, int, int, int, int, int, int) {}
void mc_web_mouse_wheel(mc_web *, int, int, int, int, int) {}
void mc_web_key(mc_web *, int, int, int, uint16_t, uint16_t, int) {}
void mc_web_focus(mc_web *, int) {}
void mc_web_ime_set_composition(mc_web *, const char *, int, int) {}
void mc_web_ime_commit(mc_web *, const char *) {}
void mc_web_ime_cancel(mc_web *) {}
void mc_web_edit(mc_web *, int) {}
}
#else
// ---------------------------------------------------------------------------------------------
namespace {

CefScopedLibraryLoader *g_loader = nullptr;
bool g_libLoaded = false;            // host only: loaded by explicit path (cef_load_library)
std::string g_appBundle;             // host only: HongMix.app (the host's own bundle is inside it)
bool g_remote = false;               // 2.9.6: Chromium runs in the helper process (mc_web_remote.mm)
bool g_inited = false;
bool g_failed = false;
NSTimer *g_pumpTimer = nil;          // watchdog (main thread)
std::string g_version;

// ---- External message pump (main thread unless noted)
// Chromium asks for each slice of work through OnScheduleMessagePumpWork (any thread). Delayed work uses ONE
// reusable run-loop timer whose fire date is moved — per the CEF contract a new request replaces the pending
// one — instead of a new timer per request piling up on the main run loop. Immediate requests queue at most
// one block. After each slice, if nothing is scheduled, the next slice comes within kMaxPumpDelay (CEF's
// cefclient pattern); a 250 ms watchdog pumps only if no slice ran at all for that long.
CFRunLoopTimerRef g_workTimer = nullptr;
std::atomic<bool> g_immediatePending{false};
double g_lastPump = 0;
bool g_inPump = false;
bool g_reentered = false;
constexpr double kMaxPumpDelay = 1.0 / 30.0;
constexpr double kWatchdogInterval = 0.25;
constexpr double kFarFuture = 1.0e9;      // "not armed": the timer repeats with this interval, so it stays valid
void doPump();

uint32_t cefModifiers(int mac) {
    uint32_t m = 0;
    NSEventModifierFlags f = (NSEventModifierFlags)(unsigned)mac;
    if (f & NSEventModifierFlagShift) m |= EVENTFLAG_SHIFT_DOWN;
    if (f & NSEventModifierFlagControl) m |= EVENTFLAG_CONTROL_DOWN;
    if (f & NSEventModifierFlagOption) m |= EVENTFLAG_ALT_DOWN;
    if (f & NSEventModifierFlagCommand) m |= EVENTFLAG_COMMAND_DOWN;
    if (f & NSEventModifierFlagCapsLock) m |= EVENTFLAG_CAPS_LOCK_ON;
    if ((unsigned)mac & (1u << 30)) m |= EVENTFLAG_LEFT_MOUSE_BUTTON;   // set by the app while dragging
    return m;
}

// SwiftUI creates its own NSApplication subclass (ignoring NSPrincipalClass), so the protocol Chromium
// needs is added to whatever class NSApp is, at runtime.
BOOL g_handlingSendEvent = NO;
IMP g_origSendEvent = nullptr;
BOOL bmIsHandlingSendEvent(id, SEL) { return g_handlingSendEvent; }
void bmSetHandlingSendEvent(id, SEL, BOOL v) { g_handlingSendEvent = v; }
void bmSendEvent(id self, SEL cmd, NSEvent *event) {
    BOOL old = g_handlingSendEvent;
    g_handlingSendEvent = YES;
    ((void (*)(id, SEL, NSEvent *))g_origSendEvent)(self, cmd, event);
    g_handlingSendEvent = old;
}
void installCefAppProtocol() {
    if ([NSApp conformsToProtocol:@protocol(CefAppProtocol)]) return;
    Class c = [NSApp class];
    class_addMethod(c, @selector(isHandlingSendEvent), (IMP)bmIsHandlingSendEvent, "B@:");
    class_addMethod(c, @selector(setHandlingSendEvent:), (IMP)bmSetHandlingSendEvent, "v@:B");
    Method m = class_getInstanceMethod(c, @selector(sendEvent:));
    g_origSendEvent = method_getImplementation(m);
    if (!class_addMethod(c, @selector(sendEvent:), (IMP)bmSendEvent, method_getTypeEncoding(m))) {
        method_setImplementation(m, (IMP)bmSendEvent);
    }
    class_addProtocol(c, @protocol(CrAppProtocol));
    class_addProtocol(c, @protocol(CrAppControlProtocol));
    class_addProtocol(c, @protocol(CefAppProtocol));
}

// 2.9.5: setting the timer's fire date and the "arm only if nothing sooner is set" check (after a slice) happen
// under one lock, so a short delay Chromium asks for from another thread can't be pushed out to kMaxPumpDelay.
std::mutex g_timerLock;

// Main thread, after a slice: arm the next slice within `delaySeconds` unless one is already due sooner.
void armWorkIfIdle(double delaySeconds) {
    if (!g_workTimer) { return; }
    std::lock_guard<std::mutex> l(g_timerLock);
    double now = CFAbsoluteTimeGetCurrent();
    double next = CFRunLoopTimerGetNextFireDate(g_workTimer);
    if (next - now < kFarFuture / 2 && next <= now + delaySeconds) return;   // armed, and at least as soon
    CFRunLoopTimerSetNextFireDate(g_workTimer, now + delaySeconds);
}

// Any thread (CFRunLoopPerformBlock / CFRunLoopTimerSetNextFireDate are thread-safe).
void scheduleWork(double delaySeconds) {
    CFRunLoopRef main = CFRunLoopGetMain();
    if (delaySeconds <= 0 || !g_workTimer) {
        if (!g_immediatePending.exchange(true)) {
            CFRunLoopPerformBlock(main, kCFRunLoopCommonModes, ^{
                g_immediatePending = false;
                doPump();
            });
        }
        CFRunLoopWakeUp(main);
        return;
    }
    std::lock_guard<std::mutex> l(g_timerLock);
    CFRunLoopTimerSetNextFireDate(g_workTimer, CFAbsoluteTimeGetCurrent() + delaySeconds);
}

void doPump() {
    if (!g_inited) return;
    // CefDoMessageLoopWork must not nest (a nested run loop inside it may run our block or timer): note it and
    // pump again right after, as cefclient does
    if (g_inPump) { g_reentered = true; return; }
    g_inPump = true;
    CefDoMessageLoopWork();
    g_inPump = false;
    g_lastPump = CFAbsoluteTimeGetCurrent();
    if (!g_inited) return;
    if (g_reentered) {
        g_reentered = false;
        scheduleWork(0);
    } else {
        armWorkIfIdle(kMaxPumpDelay);
    }
}

class App : public CefApp, public CefBrowserProcessHandler {
public:
    CefRefPtr<CefBrowserProcessHandler> GetBrowserProcessHandler() override { return this; }
    void OnBeforeCommandLineProcessing(const CefString &process_type, CefRefPtr<CefCommandLine> cl) override {
        if (!process_type.empty()) return;
        cl->AppendSwitchWithValue("autoplay-policy", "no-user-gesture-required");
        cl->AppendSwitch("disable-background-timer-throttling");
        cl->AppendSwitch("disable-renderer-backgrounding");
        cl->AppendSwitch("disable-backgrounding-occluded-windows");
        cl->AppendSwitch("use-mock-keychain");          // never prompt for the login keychain
        // Page audio reaches the mixer through CefAudioHandler only. Without this, Chromium's audio
        // service still opened the real speaker device for ~0.1 s while HongMix was loading, and many
        // interfaces / speakers click ("pop") when an output stream opens.
        cl->AppendSwitch("disable-audio-output");
    }
    // 3.0.7: Chromium hides this Mac's own addresses from pages behind random .local names. Phones on the same network
    // then could not find the intercom (every try waited 20 s). Shown only to pages this Mac serves to itself: the intercom's
    // own. No path here: Chromium compares with the bare origin, and "…/hub.html" never matched (measured).
    void OnContextInitialized() override {
        CefRefPtr<CefListValue> l = CefListValue::Create();
        l->SetString(0, "http://127.0.0.1:*");
        CefRefPtr<CefValue> v = CefValue::Create();
        v->SetList(l);
        CefString error;
        if (!CefRequestContext::GetGlobalContext()->SetPreference("webrtc.local_ips_allowed_urls", v, error))
            NSLog(@"[mc_web] intercom address setting: %s", error.ToString().c_str());
    }
    // Chromium asks for its next slice of work, either right away or after `delay_ms`. Immediate work runs
    // on the main run loop's next pass, not through a dispatch timer. Dispatch timers are coalesced with
    // other timers, and with the main window on screen Chromium's frame work then ran late: a Browser input
    // playing YouTube delivered 25 of 30 frames per second. Delayed work uses a timer with no tolerance.
    void OnScheduleMessagePumpWork(int64_t delay_ms) override {
        scheduleWork(delay_ms <= 0 ? 0 : delay_ms / 1000.0);
    }
    IMPLEMENT_REFCOUNTING(App);
};

class Client;
}  // namespace

struct mc_web {
    CefRefPtr<Client> client;
};

namespace {

std::set<Client *> g_clients;

class Client : public CefClient,
               public CefRenderHandler,
               public CefAudioHandler,
               public CefLifeSpanHandler,
               public CefLoadHandler,
               public CefDisplayHandler,
               public CefRequestHandler {
public:
    Client(int w, int h, int popups, mc_web_callbacks cb) : w_(w), h_(h), popups_(popups), cb_(cb) {}
    // CEF drops its last reference only after every render / audio / status callback has returned, so
    // this is the one safe moment to let the input go (GitHub #6: a page with audio, e.g. Suno, could
    // deliver a packet on the audio thread while the input was being torn down).
    ~Client() override {
        if (cb_.on_closed) cb_.on_closed(cb_.user);
    }

    CefRefPtr<CefRenderHandler> GetRenderHandler() override { return this; }
    CefRefPtr<CefAudioHandler> GetAudioHandler() override { return this; }
    CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
    CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
    CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
    CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }

    // ---- render
    void GetViewRect(CefRefPtr<CefBrowser>, CefRect &rect) override { rect = CefRect(0, 0, w_, h_); }
    bool GetScreenInfo(CefRefPtr<CefBrowser>, CefScreenInfo &info) override {
        info.device_scale_factor = 1.0f;
        info.depth = 24;
        info.depth_per_component = 8;
        info.rect = CefRect(0, 0, w_, h_);
        info.available_rect = info.rect;
        return true;
    }
    void OnPaint(CefRefPtr<CefBrowser>, PaintElementType type, const RectList &, const void *buffer, int width,
                 int height) override {
        if (type == PET_VIEW && cb_.on_cpu_frame && !closed_)
            cb_.on_cpu_frame(cb_.user, (const uint8_t *)buffer, width, height, width * 4);
    }
    void OnAcceleratedPaint(CefRefPtr<CefBrowser>, PaintElementType type, const RectList &,
                            const CefAcceleratedPaintInfo &info) override {
        if (type != PET_VIEW || closed_ || !cb_.on_frame || !info.shared_texture_io_surface) return;
        IOSurfaceRef s = (IOSurfaceRef)info.shared_texture_io_surface;
        cb_.on_frame(cb_.user, (void *)s, (int)IOSurfaceGetWidth(s), (int)IOSurfaceGetHeight(s));
    }

    // ---- audio (page audio goes to the mixer instead of the speakers)
    bool GetAudioParameters(CefRefPtr<CefBrowser>, CefAudioParameters &params) override {
        params.channel_layout = CEF_CHANNEL_LAYOUT_STEREO;
        params.sample_rate = 48000;
        params.frames_per_buffer = 480;
        return true;
    }
    void OnAudioStreamStarted(CefRefPtr<CefBrowser>, const CefAudioParameters &params, int channels) override {
        channels_ = channels;
        rate_ = params.sample_rate;
    }
    void OnAudioStreamPacket(CefRefPtr<CefBrowser>, const float **data, int frames, int64_t) override {
        if (cb_.on_audio && !closed_) cb_.on_audio(cb_.user, data, channels_, frames, rate_);
    }
    void OnAudioStreamStopped(CefRefPtr<CefBrowser>) override {}
    void OnAudioStreamError(CefRefPtr<CefBrowser>, const CefString &) override {}

    // ---- life span
    void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
        if (closed_) {               // closed before the browser existed: close it now, nobody owns it
            browser->GetHost()->CloseBrowser(true);
            return;
        }
        browser_ = browser;
        browser->GetHost()->SetFocus(true);
        browser->GetHost()->WasResized();
        if (!pendingURL_.empty()) {
            browser->GetMainFrame()->LoadURL(pendingURL_);
            pendingURL_.clear();
        }
    }
    /// HongMix's HTTP / TCP / Talent Cue ports on an IP address, localhost or a Bonjour (.local) name.
    static bool isControlAddress(const CefString &url) {
        CefURLParts parts;
        if (!CefParseURL(url, parts)) return false;
        const std::string port = CefString(&parts.port).ToString();
        if (port != "8088" && port != "8089" && port != "8099") return false;
        std::string host = CefString(&parts.host).ToString();        // Chromium writes it in lower case, IPv4 as digits
        while (!host.empty() && host.back() == '.') host.pop_back();
        auto endsWith = [&host](const std::string &s) {
            return host.size() >= s.size() && host.compare(host.size() - s.size(), s.size(), s) == 0;
        };
        return host.empty() || host[0] == '[' || host.find_first_not_of("0123456789.") == std::string::npos
            || endsWith("localhost") || endsWith(".local");
    }
    bool OnBeforePopup(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame>, int, const CefString &target_url,
                       const CefString &, WindowOpenDisposition, bool, const CefPopupFeatures &, CefWindowInfo &,
                       CefRefPtr<CefClient> &, CefBrowserSettings &, CefRefPtr<CefDictionaryValue> &, bool *) override {
        // MC_WEB_POPUPS_BLOCK: the page stays as it is (an ad or a login window can't take over the input)
        if (popups_ == MC_WEB_POPUPS_BLOCK) return true;
        // 3.0.2: a page's popup never opens HongMix's own control ports (this Mac's or another one's)
        if (isControlAddress(target_url)) return true;
        // default, like vMix: open popups / target=_blank in the same input
        browser->GetMainFrame()->LoadURL(target_url);
        return true;
    }
    void OnBeforeClose(CefRefPtr<CefBrowser>) override {
        browser_ = nullptr;
        g_clients.erase(this);
    }

    // ---- load / display
    // 3.0.2: the Back / Forward buttons over Preview and Program
    void sendHistory(bool back, bool forward) {
        const char s[3] = {back ? '1' : '0', forward ? '1' : '0', 0};
        if (cb_.on_status && !closed_) cb_.on_status(cb_.user, 6, s);
    }
    /// A page that changes its address without loading (a one-page web app) reports no loading state.
    void OnAddressChange(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, const CefString &) override {
        if (frame->IsMain()) sendHistory(browser->CanGoBack(), browser->CanGoForward());
    }
    void OnLoadingStateChange(CefRefPtr<CefBrowser> browser, bool isLoading, bool canGoBack, bool canGoForward) override {
        if (!cb_.on_status || closed_) return;
        sendHistory(canGoBack, canGoForward);
        if (failed_) return;         // Chromium's own error page "loads" too: the reason stays until a load succeeds
        if (!isLoading) fails_ = 0;
        std::string url = browser->GetMainFrame()->GetURL().ToString();
        cb_.on_status(cb_.user, isLoading ? 0 : 1, url.c_str());
    }
    /// A page has arrived (never called for one that could not be loaded).
    void OnLoadStart(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame, TransitionType) override {
        if (!frame->IsMain() || !failed_ || closed_) return;
        std::string url = frame->GetURL().ToString();
        if (url.rfind("chrome-error:", 0) == 0) return;
        failed_ = false;
        retry_ = 0;
        if (cb_.on_status) cb_.on_status(cb_.user, 0, url.c_str());
    }
    /// The operator navigates or reloads: no retry of the old address any more.
    void forgetFailure() { failed_ = false; fails_ = 0; retry_ = 0; }
    void OnTitleChange(CefRefPtr<CefBrowser>, const CefString &title) override {
        if (cb_.on_status && !closed_) cb_.on_status(cb_.user, 3, title.ToString().c_str());
    }
    void OnLoadError(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame, ErrorCode code, const CefString &text,
                     const CefString &url) override {
        if (!frame->IsMain() || code == ERR_ABORTED || !cb_.on_status || closed_) return;
        std::string m = "로드 실패: " + text.ToString() + " (" + url.ToString() + ")";
        cb_.on_status(cb_.user, 2, m.c_str());
        // Tried again after 2, 4, 8, 16, then every 30 s (the network or the server may not be up yet). The block does not hold
        // the client: a closed one is not in g_clients any more, and `retry_` tells an old block from the newest (main thread).
        failed_ = true;
        int wait = fails_ < 4 ? 2 << fails_ : 30;
        fails_++;
        static int64_t serial = 0;
        int64_t mine = retry_ = ++serial;
        Client *me = this;
        std::string again = url.ToString();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)wait * (int64_t)NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (!g_clients.count(me) || me->retry_ != mine || me->closed_ || me->browser_ == nullptr) return;
            me->browser_->GetMainFrame()->LoadURL(again);
        });
    }

    // ---- 2.9.2: the page's renderer process died (out of memory, crash, killed) — the input would otherwise
    // freeze on its last frame with no word. Tell the input (status 4, attempt number) and reload after
    // 1 / 2 / 4 s; more than 3 in a minute → stop trying (status 5) so a page that keeps crashing can't loop.
    void OnRenderProcessTerminated(CefRefPtr<CefBrowser> browser, TerminationStatus status, int error_code,
                                   const CefString &) override {
        if (closed_) return;
        double now = CFAbsoluteTimeGetCurrent();
        while (!crashes_.empty() && now - crashes_.front() > 60) crashes_.pop_front();
        crashes_.push_back(now);
        int n = (int)crashes_.size();
        NSLog(@"[mc_web] renderer process terminated (status %d, code %d), crash %d in the last minute",
              (int)status, error_code, n);
        if (n > 3) {
            if (cb_.on_status) cb_.on_status(cb_.user, 5, "");
            return;
        }
        if (cb_.on_status) cb_.on_status(cb_.user, 4, std::to_string(n).c_str());
        CefRefPtr<Client> me(this);
        CefRefPtr<CefBrowser> b = browser;
        // with the external message pump CEF's UI thread is the main thread
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((1 << (n - 1)) * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (me->closed_ || me->browser_ == nullptr) return;
            NSLog(@"[mc_web] reloading after renderer crash");
            b->Reload();
        });
    }

    CefRefPtr<CefBrowser> browser() { return browser_; }
    void setPendingURL(const std::string &u) { pendingURL_ = u; }
    void markClosed() { closed_ = true; }

private:
    int w_, h_;
    int popups_;                        // MC_WEB_POPUPS_*
    mc_web_callbacks cb_;
    CefRefPtr<CefBrowser> browser_;
    std::string pendingURL_;
    int channels_ = 2;
    int rate_ = 48000;
    std::atomic<bool> closed_{false};   // read on the audio thread
    std::deque<double> crashes_;        // renderer crash times (main thread)
    bool failed_ = false;               // the last load failed (main thread, like the two below)
    int fails_ = 0;                     // ... so many times in a row
    int64_t retry_ = 0;                 // the retry that waits, 0 = none
    IMPLEMENT_REFCOUNTING(Client);
};

CefRefPtr<CefBrowserHost> host(mc_web *w) {
    if (!w || !w->client || !w->client->browser()) return nullptr;
    return w->client->browser()->GetHost();
}

CefMouseEvent mouseEvent(int x, int y, int mods) {
    CefMouseEvent e;
    e.x = x;
    e.y = y;
    e.modifiers = cefModifiers(mods);
    return e;
}

NSString *appBundleNS() {
    return g_appBundle.empty() ? [[NSBundle mainBundle] bundlePath] : [NSString stringWithUTF8String:g_appBundle.c_str()];
}
std::string bundlePath(NSString *sub) {
    return std::string([[appBundleNS() stringByAppendingPathComponent:sub] UTF8String]);
}
NSString *frameworksPath() { return [appBundleNS() stringByAppendingPathComponent:@"Contents/Frameworks"]; }

}  // namespace

extern "C" {

void mc_web_set_app_bundle(const char *path) { g_appBundle = path ? path : ""; }

void mc_web_set_out_of_process(int on) {
    if (g_loader || g_libLoaded || g_inited) return;          // Chromium is already in this process
    if (!on) { g_remote = false; return; }
    NSString *host = [appBundleNS() stringByAppendingPathComponent:
                      @"Contents/Helpers/HongMix Web Host.app/Contents/MacOS/HongMix Web Host"];
    g_remote = [[NSFileManager defaultManager] isExecutableFileAtPath:host];
    if (!g_remote) NSLog(@"[mc_web] out-of-process Chromium asked for, but %@ is missing: in-process as before", host);
}
int mc_web_out_of_process(void) { return g_remote; }

int mc_web_available(void) {
    NSString *fw = [frameworksPath()
        stringByAppendingPathComponent:@"Chromium Embedded Framework.framework/Chromium Embedded Framework"];
    NSString *helper = [frameworksPath()
        stringByAppendingPathComponent:@"HongMix Helper.app/Contents/MacOS/HongMix Helper"];
    return [[NSFileManager defaultManager] fileExistsAtPath:fw] &&
           [[NSFileManager defaultManager] fileExistsAtPath:helper] && !g_failed;
}

const char *mc_web_version(void) {
    if (g_version.empty()) {
        char b[96];
        snprintf(b, sizeof(b), "Chromium %d.%d.%d.%d (CEF %d.%d.%d)", CHROME_VERSION_MAJOR, CHROME_VERSION_MINOR,
                 CHROME_VERSION_BUILD, CHROME_VERSION_PATCH, CEF_VERSION_MAJOR, CEF_VERSION_MINOR, CEF_VERSION_PATCH);
        g_version = b;
    }
    return g_version.c_str();
}

/* Loads the Chromium framework only (no CefInitialize, no helper processes). Its static initialisers hook malloc;
   a decoder thread freeing memory at that moment crashed inside them, so HongMix loads it at launch, before any
   engine thread exists (HongMixMain), not when the first browser input starts — e.g. one added during a show. */
int mc_web_preload(void) {
    if (g_remote) return mc_web_available();   // nothing to load here: the helper process loads Chromium
    if (g_loader || g_libLoaded) return 1;
    if (g_failed || !mc_web_available()) return 0;
    if (!g_appBundle.empty()) {                // host: the framework is in HongMix.app, not next to us
        std::string fw = bundlePath(@"Contents/Frameworks/Chromium Embedded Framework.framework/Chromium Embedded Framework");
        if (!cef_load_library(fw.c_str())) {
            NSLog(@"[mc_web] failed to load the Chromium Embedded Framework");
            g_failed = true;
            return 0;
        }
        g_libLoaded = true;
        return 1;
    }
    g_loader = new CefScopedLibraryLoader();
    if (!g_loader->LoadInMain()) {
        NSLog(@"[mc_web] failed to load the Chromium Embedded Framework");
        delete g_loader;
        g_loader = nullptr;
        g_failed = true;
        return 0;
    }
    return 1;
}

int mc_web_loaded(void) { return g_remote ? mc_web_available() : (g_loader != nullptr || g_libLoaded); }

int mc_web_init(void) {
    if (g_remote) return mc_web_available() && mcr_init();
    if (g_inited) return 1;
    if (g_failed || !mc_web_available()) return 0;
    // 2.9.5: Chromium is loaded only at launch (its malloc hook can't safely go in while engine threads run, and
    // once in, every allocation of the process goes through it). Not loaded then = not this session.
    if (!g_loader && !g_libLoaded) return 0;
    installCefAppProtocol();
    if (![NSApp conformsToProtocol:@protocol(CefAppProtocol)]) {
        NSLog(@"[mc_web] NSApp (%@) is not a CefAppProtocol application — check NSPrincipalClass", [NSApp class]);
        g_failed = true;
        return 0;
    }
    if (!mc_web_preload()) return 0;      // normally done at launch already
    NSArray *args = [[NSProcessInfo processInfo] arguments];
    std::vector<char *> argv;
    for (NSString *a in args) argv.push_back(strdup([a UTF8String]));
    CefMainArgs main_args((int)argv.size(), argv.data());

    CefSettings s;
    s.no_sandbox = true;
    s.windowless_rendering_enabled = true;
    s.external_message_pump = true;
    s.multi_threaded_message_loop = false;
    s.log_severity = LOGSEVERITY_WARNING;
    CefString(&s.browser_subprocess_path) = bundlePath(@"Contents/Frameworks/HongMix Helper.app/Contents/MacOS/HongMix Helper");
    CefString(&s.framework_dir_path) = bundlePath(@"Contents/Frameworks/Chromium Embedded Framework.framework");
    CefString(&s.main_bundle_path) = std::string([appBundleNS() UTF8String]);
    NSString *support = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES) firstObject];
    NSString *cache = [support stringByAppendingPathComponent:@"HongMix/Browser"];
    [[NSFileManager defaultManager] createDirectoryAtPath:cache withIntermediateDirectories:YES attributes:nil error:nil];
    CefString(&s.root_cache_path) = std::string([cache UTF8String]);
    CefString(&s.cache_path) = std::string([[cache stringByAppendingPathComponent:@"Default"] UTF8String]);
    CefString(&s.locale) = "ko";
    // diagnostics only: HONGMIX_CEF_DEBUG_PORT=9222 opens the DevTools protocol on 127.0.0.1 (off by default)
    if (const char *dbg = getenv("HONGMIX_CEF_DEBUG_PORT")) {
        int port = atoi(dbg);
        if (port >= 1024 && port <= 65535) s.remote_debugging_port = port;
    }

    // the one delayed-work timer, before CefInitialize (which may already ask for work): created disarmed (far
    // future), armed by moving its fire date
    if (!g_workTimer) {
        g_workTimer = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + kFarFuture,
                                                      kFarFuture, 0, 0, ^(CFRunLoopTimerRef) { doPump(); });
        CFRunLoopTimerSetTolerance(g_workTimer, 0);
        CFRunLoopAddTimer(CFRunLoopGetMain(), g_workTimer, kCFRunLoopCommonModes);
    }

    CefRefPtr<App> app(new App());
    if (!CefInitialize(main_args, s, app.get(), nullptr)) {
        NSLog(@"[mc_web] CefInitialize failed");
        g_failed = true;
        return 0;
    }
    g_inited = true;
    // watchdog in case a scheduled wake-up is ever missed: pumps only when no slice ran for 250 ms
    // (it was a fixed 60 Hz pump on top of the scheduled ones)
    g_lastPump = CFAbsoluteTimeGetCurrent();
    g_pumpTimer = [NSTimer timerWithTimeInterval:kWatchdogInterval repeats:YES block:^(NSTimer *) {
        if (CFAbsoluteTimeGetCurrent() - g_lastPump >= kWatchdogInterval) doPump();
    }];
    [[NSRunLoop mainRunLoop] addTimer:g_pumpTimer forMode:NSRunLoopCommonModes];
    scheduleWork(0);
    return 1;
}

void mc_web_shutdown(void) {
    if (g_remote) { mcr_shutdown(); return; }
    if (!g_inited) return;
    for (Client *c : std::set<Client *>(g_clients)) {
        c->markClosed();
        if (c->browser()) c->browser()->GetHost()->CloseBrowser(true);
    }
    for (int i = 0; i < 50 && !g_clients.empty(); i++) {
        CefDoMessageLoopWork();
        [NSThread sleepForTimeInterval:0.01];
    }
    [g_pumpTimer invalidate];
    g_pumpTimer = nil;
    g_inited = false;
    CefShutdown();
    // after CefShutdown: no Chromium thread can be inside scheduleWork using the timer any more
    if (g_workTimer) {
        CFRunLoopTimerInvalidate(g_workTimer);
        CFRelease(g_workTimer);
        g_workTimer = nullptr;
    }
    delete g_loader;
    g_loader = nullptr;
    if (g_libLoaded) { cef_unload_library(); g_libLoaded = false; }
}

mc_web *mc_web_open(const char *url, int width, int height, int fps, int transparent, int popups,
                    mc_web_callbacks cb) {
    if (g_remote) return mcr_open(url, width, height, fps, transparent, popups, cb);
    if (!mc_web_init()) {
        if (cb.on_closed) cb.on_closed(cb.user);      // no Client: hand `user` back right away
        return nullptr;
    }
    mc_web *w = new mc_web();
    w->client = new Client(width, height, popups, cb);
    g_clients.insert(w->client.get());
    CefWindowInfo wi;
    wi.SetAsWindowless(nullptr);
    wi.shared_texture_enabled = true;                      // GPU frames (IOSurface), no CPU copies
    CefBrowserSettings bs;
    bs.windowless_frame_rate = fps > 0 ? (fps > 60 ? 60 : fps) : 60;
    bs.background_color = transparent ? 0x00000000 : 0xFFFFFFFF;
    std::string u = url ? url : "about:blank";
    if (!CefBrowserHost::CreateBrowser(wi, w->client.get(), u, bs, nullptr, nullptr)) {
        g_clients.erase(w->client.get());
        delete w;
        return nullptr;
    }
    return w;
}

void mc_web_close(mc_web *w) {
    if (g_remote) { mcr_close(w); return; }
    if (!w) return;
    if (w->client) {
        w->client->markClosed();
        if (w->client->browser()) w->client->browser()->GetHost()->CloseBrowser(true);
    }
    delete w;
}

void mc_web_navigate(mc_web *w, const char *url) {
    if (!w || !url) return;
    if (g_remote) { mcr_simple(w, MCW_NAVIGATE, nullptr, 0, url); return; }
    w->client->forgetFailure();
    if (w->client->browser()) w->client->browser()->GetMainFrame()->LoadURL(url);
    else w->client->setPendingURL(url);
}
void mc_web_reload(mc_web *w) { if (g_remote) { mcr_simple(w, MCW_RELOAD, nullptr, 0, nullptr); return; } if (w && w->client->browser()) { w->client->forgetFailure(); w->client->browser()->Reload(); } }
void mc_web_back(mc_web *w) { if (g_remote) { mcr_simple(w, MCW_BACK, nullptr, 0, nullptr); return; } if (w && w->client->browser()) { w->client->forgetFailure(); w->client->browser()->GoBack(); } }
void mc_web_forward(mc_web *w) { if (g_remote) { mcr_simple(w, MCW_FORWARD, nullptr, 0, nullptr); return; } if (w && w->client->browser()) { w->client->forgetFailure(); w->client->browser()->GoForward(); } }
void mc_web_set_fps(mc_web *w, int fps) {
    if (g_remote) { int32_t a[1] = {fps}; mcr_simple(w, MCW_SET_FPS, a, 1, nullptr); return; }
    auto h = host(w);
    if (!h) return;
    int was = h->GetWindowlessFrameRate();
    h->SetWindowlessFrameRate(fps > 60 ? 60 : fps);
    if (fps > was) h->Invalidate(PET_VIEW);   // faster again: paint now instead of after the slow frame's wait
}
void mc_web_eval_js(mc_web *w, const char *js) {
    if (g_remote) { if (js) mcr_simple(w, MCW_EVAL_JS, nullptr, 0, js); return; }
    if (w && js && w->client->browser()) {
        CefRefPtr<CefFrame> f = w->client->browser()->GetMainFrame();
        f->ExecuteJavaScript(js, f->GetURL(), 0);
    }
}

void mc_web_mouse_move(mc_web *w, int x, int y, int mods, int leave) {
    if (g_remote) { int32_t a[4] = {x, y, mods, leave}; mcr_simple(w, MCW_MOUSE_MOVE, a, 4, nullptr); return; }
    if (auto h = host(w)) h->SendMouseMoveEvent(mouseEvent(x, y, mods), leave != 0);
}
void mc_web_mouse_button(mc_web *w, int x, int y, int button, int up, int clicks, int mods) {
    if (g_remote) {
        int32_t a[6] = {x, y, button, up, clicks, mods};
        mcr_simple(w, MCW_MOUSE_BUTTON, a, 6, nullptr);
        return;
    }
    auto h = host(w);
    if (!h) return;
    if (!up) h->SetFocus(true);
    cef_mouse_button_type_t t = button == 2 ? MBT_RIGHT : (button == 1 ? MBT_MIDDLE : MBT_LEFT);
    h->SendMouseClickEvent(mouseEvent(x, y, mods), t, up != 0, clicks > 0 ? clicks : 1);
}
void mc_web_mouse_wheel(mc_web *w, int x, int y, int dx, int dy, int mods) {
    if (g_remote) { int32_t a[5] = {x, y, dx, dy, mods}; mcr_simple(w, MCW_MOUSE_WHEEL, a, 5, nullptr); return; }
    if (auto h = host(w)) h->SendMouseWheelEvent(mouseEvent(x, y, mods), dx, dy);
}
void mc_web_key(mc_web *w, int type, int mac_code, int win_code, uint16_t ch, uint16_t unmod, int mods) {
    if (g_remote) {
        int32_t a[6] = {type, mac_code, win_code, ch, unmod, mods};
        mcr_simple(w, MCW_KEY, a, 6, nullptr);
        return;
    }
    auto h = host(w);
    if (!h) return;
    CefKeyEvent e;
    e.type = type == 1 ? KEYEVENT_KEYUP : (type == 2 ? KEYEVENT_CHAR : KEYEVENT_RAWKEYDOWN);
    e.modifiers = cefModifiers(mods);
    e.native_key_code = mac_code;
    e.windows_key_code = win_code;
    e.character = ch;
    e.unmodified_character = unmod;
    h->SendKeyEvent(e);
}
void mc_web_focus(mc_web *w, int focus) {
    if (g_remote) { int32_t a[1] = {focus}; mcr_simple(w, MCW_FOCUS, a, 1, nullptr); return; }
    if (auto h = host(w)) h->SetFocus(focus != 0); }
void mc_web_ime_set_composition(mc_web *w, const char *utf8, int sel_start, int sel_end) {
    if (g_remote) {
        int32_t a[2] = {sel_start, sel_end};
        if (utf8) mcr_simple(w, MCW_IME_SET, a, 2, utf8);
        return;
    }
    auto h = host(w);
    if (!h || !utf8) return;
    CefString text(utf8);
    std::vector<CefCompositionUnderline> lines;
    CefCompositionUnderline u;
    u.range = CefRange(0, (uint32_t)text.length());
    u.color = 0xFF000000;
    u.background_color = 0;
    u.thick = 0;
    lines.push_back(u);
    h->ImeSetComposition(text, lines, CefRange::InvalidRange(), CefRange((uint32_t)sel_start, (uint32_t)sel_end));
}
void mc_web_ime_commit(mc_web *w, const char *utf8) {
    if (g_remote) { mcr_simple(w, MCW_IME_COMMIT, nullptr, 0, utf8 ? utf8 : ""); return; }
    if (auto h = host(w)) h->ImeCommitText(CefString(utf8 ? utf8 : ""), CefRange::InvalidRange(), 0);
}
void mc_web_ime_cancel(mc_web *w) {
    if (g_remote) { mcr_simple(w, MCW_IME_CANCEL, nullptr, 0, nullptr); return; }
    if (auto h = host(w)) h->ImeCancelComposition(); }
void mc_web_edit(mc_web *w, int cmd) {
    if (g_remote) { int32_t a[1] = {cmd}; mcr_simple(w, MCW_EDIT, a, 1, nullptr); return; }
    if (!w || !w->client->browser()) return;
    CefRefPtr<CefFrame> f = w->client->browser()->GetFocusedFrame();
    if (!f) f = w->client->browser()->GetMainFrame();
    switch (cmd) {
    case 0: f->Copy(); break;
    case 1: f->Cut(); break;
    case 2: f->Paste(); break;
    case 3: f->SelectAll(); break;
    case 4: f->Undo(); break;
    case 5: f->Redo(); break;
    }
}

}  // extern "C"
#endif
