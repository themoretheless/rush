// Tests of runtime/arm64/window.S. Without "show" nothing appears on a screen: the window stays hidden, and the events are made here.
//   window [show]      with "show" a small window stands behind the others for half a second and takes nothing from the person
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include "rt.h"
#include <pthread.h>
#include <sys/mman.h>

i64 rt_window_open(const char *title, i64 n, i64 w, i64 h);
i64 rt_window_next(i64 window, i64 *out);
i64 rt_window_text(i64 window, char *out, i64 room);
i64 rt_window_present(i64 window, const void *pixels, i64 w, i64 h);
void rt_window_close(i64 window);
i64 rt__window_paint(id<MTLTexture> t, void *drawable, const void *pixels, i64 w, i64 h);

enum { NS, WIDTH, HEIGHT, MOUSE_X, MOUSE_Y, WHEEL, NDOWN, NPRESSED, NTEXT, KEYS };
static int bad;
static i64 f[300];
#define CHECK(c, ...) do { if (!(c)) { bad++; printf("line %d: ", __LINE__); printf(__VA_ARGS__); printf("\n"); } } while (0)

static NSWindow *window(void) { return [NSApp windows].lastObject; }
static void key(int type, int code, NSString *chars, int flags, NSWindow *w) {
    NSEvent *e = [NSEvent keyEventWithType:type location:NSZeroPoint modifierFlags:flags timestamp:0 windowNumber:w.windowNumber context:nil
                                characters:chars charactersIgnoringModifiers:chars isARepeat:NO keyCode:code];
    [NSApp postEvent:e atStart:NO];
}
static void mouse(int type, double x, double y, NSWindow *w) {
    NSEvent *e = [NSEvent mouseEventWithType:type location:NSMakePoint(x, y) modifierFlags:0 timestamp:0 windowNumber:w.windowNumber context:nil
                                 eventNumber:0 clickCount:1 pressure:1];
    [NSApp postEvent:e atStart:NO];
}
static int down(i64 k) { for (int i = 0; i < f[NDOWN]; i++) if (f[KEYS + i] == k) return 1; return 0; }
static int pressed(i64 k) { for (int i = 0; i < f[NPRESSED]; i++) if (f[KEYS + f[NDOWN] + i] == k) return 1; return 0; }
static i64 next(i64 w) { memset(f, 0x55, sizeof f); return rt_window_next(w, f); }
static double real(int i) { double d; memcpy(&d, &f[i], 8); return d; }

static IMP answer(SEL what, id with) {
    return method_setImplementation(class_getInstanceMethod([NSEvent class], what), imp_implementationWithBlock(^id(id e) { return with; }));
}
static void answer_back(SEL what, IMP was) { method_setImplementation(class_getInstanceMethod([NSEvent class], what), was); }

static void *elsewhere(void *x) { CHECK(rt_window_open("x", 1, 100, 100) == -1, "opened by another thread"); return 0; }

static void test_events(void) {
    char text[300];
    i64 w = rt_window_open("Käfer", 6, 320, 200);
    CHECK(w > 0, "open gives %lld", w);
    if (w <= 0) return;
    NSWindow *n = window();
    CHECK([n.title isEqualToString:@"Käfer"], "title");
    CHECK(next(w) == 1 && f[NS] == 16666667 && f[WIDTH] == 320 && f[HEIGHT] == 200, "%lld ns, %lld x %lld", f[NS], f[WIDTH], f[HEIGHT]);
    CHECK(f[NDOWN] == 0 && f[NPRESSED] == 0 && f[NTEXT] == 0, "something is down");
    key(NSEventTypeKeyDown, 0, @"a", 0, n);
    CHECK(next(w) == 1 && down('a') && pressed('a') && f[NDOWN] == 1 && f[NPRESSED] == 1, "a goes down");
    CHECK(rt_window_text(w, text, 256) == 1 && text[0] == 'a', "text of a");
    key(NSEventTypeKeyDown, 0, @"a", 0, n);         // repeated
    CHECK(next(w) == 1 && down('a') && !pressed('a'), "a stays down");
    CHECK(rt_window_text(w, text, 256) == 1, "a repeated key writes");
    key(NSEventTypeKeyUp, 0, @"a", 0, n);
    CHECK(next(w) == 1 && f[NDOWN] == 0 && f[NPRESSED] == 0, "a is up");
    key(NSEventTypeKeyDown, 0, @"a", 0, n);
    key(NSEventTypeKeyUp, 0, @"a", 0, n);
    CHECK(next(w) == 1 && f[NDOWN] == 0 && pressed('a'), "down and up inside of a frame");
    rt_window_text(w, text, 256);
    static const struct { int code, k; unichar c; } s[] = { { 123, 1, NSLeftArrowFunctionKey }, { 124, 2, NSRightArrowFunctionKey }, { 126, 3, NSUpArrowFunctionKey },
        { 125, 4, NSDownArrowFunctionKey }, { 49, 5, ' ' }, { 36, 6, 13 }, { 53, 7, 27 }, { 48, 8, 9 } };
    for (int i = 0; i < 8; i++) key(NSEventTypeKeyDown, s[i].code, [NSString stringWithCharacters:&s[i].c length:1], 0, n);
    CHECK(next(w) == 1 && f[NDOWN] == 8 && f[NPRESSED] == 8, "%lld special keys", f[NDOWN]);
    for (int i = 0; i < 8; i++) CHECK(down(s[i].k) && pressed(s[i].k), "key %d", s[i].k);
    CHECK(rt_window_text(w, text, 256) == 1 && text[0] == ' ', "text of special keys");
    // The window loses the keyboard: all keys are up
    [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidResignKeyNotification object:n];
    CHECK(next(w) == 1 && f[NDOWN] == 0, "keys are down in a window without keyboard");
    [NSApp postEvent:[NSEvent keyEventWithType:NSEventTypeFlagsChanged location:NSZeroPoint modifierFlags:NSEventModifierFlagShift | NSEventModifierFlagOption timestamp:0
        windowNumber:n.windowNumber context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:56] atStart:NO];
    CHECK(next(w) == 1 && down(9) && down(11) && !down(10) && pressed(9), "Shift and Alt");
    // The system looks up the text of a key itself, and a wheel has no window: for these two we answer for it
    IMP was = answer(@selector(characters), @"ä€");
    key(NSEventTypeKeyDown, 0, @"a", 0, n);
    next(w);
    answer_back(@selector(characters), was);
    i64 many_bytes = rt_window_text(w, text, 256);
    CHECK(many_bytes == 5 && !memcmp(text, "ä€", 5), "text with more bytes: %lld, %.*s", many_bytes, (int)many_bytes, text);
    CHECK(rt_window_text(w, text, 256) == 0, "text is given twice");
    for (int i = 0; i < 300; i++) key(NSEventTypeKeyDown, i % 40, @"é", 0, n);
    CHECK(next(w) == 1 && f[NPRESSED] <= 64 && f[NTEXT] == 256, "many keys: %lld pressed, %lld bytes", f[NPRESSED], f[NTEXT]);
    CHECK(rt_window_text(w, text, 10) == 0, "text without room");
    mouse(NSEventTypeMouseMoved, 30, 150, n);
    CHECK(next(w) == 1 && real(MOUSE_X) == 30 && real(MOUSE_Y) == 50, "mouse at %f, %f", real(MOUSE_X), real(MOUSE_Y));
    mouse(NSEventTypeRightMouseDown, 10, 190, n);
    CHECK(next(w) == 1 && down(13) && pressed(13) && real(MOUSE_Y) == 10, "right button");
    mouse(NSEventTypeRightMouseUp, 10, 190, n);
    CHECK(next(w) == 1 && !down(13), "right button up");
    for (int i = 0; i < 20000; i++) if (i % 500 == 0) mouse(NSEventTypeMouseMoved, i % 300, 50, n);
    CHECK(next(w) == 1, "many events");
    was = answer(@selector(window), n);
    for (int i = 0; i < 2; i++) {
        CGEventRef c = CGEventCreateScrollWheelEvent(0, kCGScrollEventUnitLine, 1, 3);
        [NSApp postEvent:[NSEvent eventWithCGEvent:c] atStart:NO];
        CFRelease(c);
    }
    CHECK(next(w) == 1 && real(WHEEL) > 0, "wheel %f", real(WHEEL));
    answer_back(@selector(window), was);
    CHECK(next(w) == 1 && real(WHEEL) == 0, "wheel stays at %f", real(WHEEL));
    // Frames come as fast as a screen takes them
    double from = CACurrentMediaTime();
    for (int i = 0; i < 30; i++) next(w);
    double rate = 30 / (CACurrentMediaTime() - from);
    CHECK(rate < 260, "%.0f frames in a second", rate);
    key(NSEventTypeKeyDown, 13, @"w", NSEventModifierFlagCommand, n);
    CHECK(next(w) == 0 && next(w) == 0, "Command W does not close");
    u32 p = 0;
    CHECK(rt_window_present(w, &p, 1, 1) == 0, "a closed window shows a picture");
    rt_window_close(w);
    rt_window_close(w);

    w = rt_window_open("", 0, 100, 100);
    CHECK(next(w) == 1, "second window");
    [window() close];
    CHECK(next(w) == 0, "closed by its button");
    rt_window_close(w);
    w = rt_window_open("\xff", 1, 1, 1);
    CHECK(next(w) == 1, "third window");
    [NSApp terminate:nil];
    CHECK(next(w) == 0, "Quit");
    rt_window_close(w);
    i64 many[9];
    for (int i = 0; i < 9; i++) many[i] = rt_window_open("many", 4, 50, 50);
    CHECK(many[7] > 0 && many[8] == -3, "the ninth window: %lld", many[8]);
    for (int i = 0; i < 8; i++) rt_window_close(many[i]);
}

static void test_paint(void) {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice();
    static const int sizes[][3] = { { 1, 1, 0 }, { 37, 11, 1 }, { 640, 360, 0 }, { 641, 359, 12 }, { 1280, 720, 0 }, { 333, 777, 16380 }, { 512, 512, 2 }, { 16384, 3, 4 } };
    for (int i = 0; i < 8; i++) {
        int w = sizes[i][0], h = sizes[i][1], off = sizes[i][2];
        i64 bytes = 4ll * w * h;
        unsigned char *m = mmap(0, bytes + 32768, 3, MAP_ANON | MAP_PRIVATE, -1, 0), *p = m + off;
        for (i64 k = 0; k < bytes; k++) p[k] = k * 7919 >> 5;
        if (i == 4) mprotect(m, bytes + 32768, PROT_READ);
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:w height:h mipmapped:NO];
        td.usage = MTLTextureUsageShaderWrite; td.storageMode = MTLStorageModeShared;
        id<MTLTexture> t = [d newTextureWithDescriptor:td];
        i64 how = rt__window_paint(t, 0, p, w, h);
        CHECK(how == (bytes >= 65536 && off % 4 == 0 ? 1 : 2) || (i == 4 && how), "%d x %d at %d: %lld", w, h, off, how);
        unsigned char *q = malloc(bytes);
        [t getBytes:q bytesPerRow:4 * w fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
        i64 wrong = 0;
        for (i64 k = 0; k < bytes; k += 4) wrong += q[k] != p[k + 2] || q[k + 1] != p[k + 1] || q[k + 2] != p[k] || q[k + 3] != p[k + 3];
        CHECK(!wrong, "%lld wrong pixels of %d x %d", wrong, w, h);
        munmap(m, bytes + 32768);
        free(q);
    }
}

static void test_show(void) {
    setenv("RUSH_WINDOW", "quiet", 1);
    pid_t before = [NSWorkspace sharedWorkspace].frontmostApplication.processIdentifier;
    i64 w = rt_window_open("Rush test", 9, 160, 100);
    int size = 160 * 100;
    u32 *p = valloc(4 * 640 * 400), n = 0, shown = 0, active = 0, had_key = 0;
    double from = CACurrentMediaTime(), slow = 0;
    while (next(w) && n < 40) {
        i64 W = n < 20 ? 160 : 640, H = n < 20 ? 100 : 400;
        for (i64 i = 0; i < W * H; i++) p[i] = 0xff000000 | (i % W) << 8 | (n * 6);
        double t = CACurrentMediaTime();
        i64 how = rt_window_present(w, p, W, H);
        slow = MAX(slow, CACurrentMediaTime() - t);
        shown += how != 0; n++;
        active |= [NSApp isActive]; had_key |= window().isKeyWindow;
    }
    printf("%d of %d pictures shown in %.0f ms, the slowest call took %.1f ms\n", shown, n, (CACurrentMediaTime() - from) * 1000, slow * 1000);
    CHECK(shown >= 38, "only %d pictures", shown);
    NSRunningApplication *front = [NSWorkspace sharedWorkspace].frontmostApplication;
    printf("in front: %d before, %d now, we are %d, active: %d, key: %d\n", before, front.processIdentifier, getpid(), active, had_key);
    CHECK(front.processIdentifier != getpid() && !active && !had_key, "the window took the focus");
    rt_window_close(w);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        int show = argc > 1 && !strcmp(argv[1], "show");
        setenv("RUSH_WINDOW", show ? "quiet" : "hidden", 1);
        pthread_t t;
        pthread_create(&t, 0, elsewhere, 0);
        pthread_join(t, 0);
        if (show) test_show();
        else {
            // AppKit recomputes unmodified characters using the active keyboard layout.
            // Use the unmodified characters provided by the synthetic events instead.
            SEL plain = @selector(charactersByApplyingModifiers:);
            IMP synthetic = imp_implementationWithBlock(^NSString *(NSEvent *event, NSEventModifierFlags flags) {
                CHECK(flags == 0, "expected unmodified key");
                return event.charactersIgnoringModifiers;
            });
            IMP original = method_setImplementation(class_getInstanceMethod([NSEvent class], plain), synthetic);
            test_events();
            answer_back(plain, original);
            imp_removeBlock(synthetic);
            test_paint();
        }
        printf("window: %d wrong\n", bad);
        return bad != 0;
    }
}
