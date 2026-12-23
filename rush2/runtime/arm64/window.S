// A window with a picture in it, keys, mouse and time between frames: module window of the library. docs/gpu.md, section Windows.
// AppKit belongs to the first thread of the process, the one that runs main. Nothing of it is loaded before the first window is opened
#include "rt.inc"

#ifndef __ELF__                         // Linux has other files for this

#define WINDOWS 8
#define CLOCK_STEADY 8                  // CLOCK_UPTIME_RAW
#define KEYS 136                        // 0..127: number of the key on the keyboard, then these
#define KEY_MOUSE 128                   // left, right
#define KEY_SHIFT 130                   // shift, control, alt: 3 places
#define PRESSED_MOST 64
#define TEXT_MOST 256
#define PICTURE_MOST 16384              // pixels of a side: the limit of a texture
#define COPY_BELOW 65536                // bytes: a small picture is copied
#define EVENTS_MOST 10000               // in one frame

// Numbers of keys as the library knows them; 33 and more is a letter: the character without Shift
#define K_LEFT 1
#define K_RIGHT 2
#define K_UP 3
#define K_DOWN 4
#define K_SPACE 5
#define K_ENTER 6
#define K_ESCAPE 7
#define K_TAB 8
#define K_SHIFT 9                       // control, alt follow
#define K_MOUSE 12                      // left, right

#define W_USED 0
#define W_OBJECT 8
#define W_LAYER 16
#define W_CLOSED 24
#define W_LAST 32                       // time of the frame before, 0 = none
#define W_WIDTH 40                      // of the picture shown last, doubles
#define W_HEIGHT 48
#define W_MOUSE 56                      // x, y from the top left corner in points, doubles
#define W_WHEEL 72                      // lines since the last frame, a double
#define W_NPRESSED 80
#define W_NTEXT 88
#define W_VIEW 96
#define W_HELD 128                      // KEYS numbers of 32 bits, 0 = up
#define W_PRESSED (W_HELD + 4 * KEYS)
#define W_TEXT (W_PRESSED + 4 * PRESSED_MOST)
#define W_BYTES (W_TEXT + TEXT_MOST)

// What rt_window_next tells: words, then the numbers of the keys
#define FRAME_NS 0
#define FRAME_WIDTH 8
#define FRAME_HEIGHT 16
#define FRAME_MOUSE 24                  // two doubles
#define FRAME_WHEEL 40
#define FRAME_NDOWN 48
#define FRAME_NPRESSED 56
#define FRAME_NTEXT 64
#define FRAME_KEYS 72                   // KEYS + PRESSED_MOST words at most

#define APP 0
#define APP_QUEUE 8
#define APP_PIPE 16
#define APP_DELEGATE 24
#define APP_MODE 32                     // text: the mode of the loop of events
#define APP_DEVICE 40
#define APP_BYTES 48

#define EVENT_LEFT_DOWN 1
#define EVENT_LEFT_UP 2
#define EVENT_RIGHT_DOWN 3
#define EVENT_RIGHT_UP 4
#define EVENT_MOVED 5
#define EVENT_LEFT_DRAGGED 6
#define EVENT_RIGHT_DRAGGED 7
#define EVENT_KEY_DOWN 10
#define EVENT_KEY_UP 11
#define EVENT_FLAGS 12
#define EVENT_WHEEL 22
#define FLAG_SHIFT 17                   // bits: shift, control, option, command
#define FLAG_CONTROL 18
#define FLAG_COMMAND 20

#define OPEN_QUIET 1                    // for tests: behind the others, without taking the keyboard
#define OPEN_HIDDEN 2                   // on no screen
#define STYLE 15                        // title, close, minimise, resize
#define FORMAT_BGRA 80

.zerofill __DATA, __bss, Lwindows, WINDOWS * W_BYTES, 4
.zerofill __DATA, __bss, Lapp, APP_BYTES, 4

#define SELS_TABLE _rt__window_sels
#include "objc.inc"
MESSAGE alloc, "alloc"
MESSAGE init, "init"
MESSAGE string, "stringWithUTF8String:"
MESSAGE utf8, "UTF8String"
MESSAGE length, "length"
MESSAGE character, "characterAtIndex:"
MESSAGE shared, "sharedApplication"
MESSAGE policy, "setActivationPolicy:"
MESSAGE launched, "finishLaunching"
MESSAGE activate, "activateIgnoringOtherApps:"
MESSAGE set_delegate, "setDelegate:"
MESSAGE new_window, "initWithContentRect:styleMask:backing:defer:"
MESSAGE keep, "setReleasedWhenClosed:"
MESSAGE title, "setTitle:"
MESSAGE moved, "setAcceptsMouseMovedEvents:"
MESSAGE center, "center"
MESSAGE view, "contentView"
MESSAGE set_layer, "setLayer:"
MESSAGE wants_layer, "setWantsLayer:"
MESSAGE front, "makeKeyAndOrderFront:"
MESSAGE front_quiet, "orderFrontRegardless"
MESSAGE close, "close"
MESSAGE bounds, "bounds"
MESSAGE screen, "screen"
MESSAGE rate, "maximumFramesPerSecond"
MESSAGE pointer, "mouseLocationOutsideOfEventStream"
MESSAGE set_device, "setDevice:"
MESSAGE set_format, "setPixelFormat:"
MESSAGE framebuffer_only, "setFramebufferOnly:"
MESSAGE drawables, "setMaximumDrawableCount:"
MESSAGE gravity, "setContentsGravity:"
MESSAGE magnify, "setMagnificationFilter:"
MESSAGE opaque, "setOpaque:"
MESSAGE srgb, "sRGBColorSpace"
MESSAGE cg, "CGColorSpace"
MESSAGE set_space, "setColorspace:"
MESSAGE drawable_size, "setDrawableSize:"
MESSAGE next_drawable, "nextDrawable"
MESSAGE texture, "texture"
MESSAGE date, "dateWithTimeIntervalSinceNow:"
MESSAGE next_event, "nextEventMatchingMask:untilDate:inMode:dequeue:"
MESSAGE send_event, "sendEvent:"
MESSAGE type, "type"
MESSAGE event_window, "window"
MESSAGE place, "locationInWindow"
MESSAGE key_code, "keyCode"
MESSAGE flags, "modifierFlags"
MESSAGE repeats, "isARepeat"
MESSAGE characters, "characters"
MESSAGE plain, "charactersByApplyingModifiers:"
MESSAGE delta, "deltaY"
MESSAGE object, "object"
MESSAGE queue, "newCommandQueue"
MESSAGE library, "newLibraryWithSource:options:error:"
MESSAGE function, "newFunctionWithName:"
MESSAGE pipeline, "newComputePipelineStateWithFunction:error:"
MESSAGE nocopy, "newBufferWithBytesNoCopy:length:options:deallocator:"
MESSAGE copy, "newBufferWithBytes:length:options:"
MESSAGE commands, "commandBuffer"
MESSAGE encoder, "computeCommandEncoder"
MESSAGE set_pipeline, "setComputePipelineState:"
MESSAGE set_buffer, "setBuffer:offset:atIndex:"
MESSAGE set_bytes, "setBytes:length:atIndex:"
MESSAGE set_texture, "setTexture:atIndex:"
MESSAGE dispatch, "dispatchThreads:threadsPerThreadgroup:"
MESSAGE end_encoding, "endEncoding"
MESSAGE present, "presentDrawable:"
MESSAGE commit, "commit"
MESSAGE wait, "waitUntilCompleted"
OBJC_ROUTINES

.section __TEXT,__cstring,cstring_literals
Lpath_app: .asciz "/System/Library/Frameworks/AppKit.framework/AppKit"
Lpath_core: .asciz "/System/Library/Frameworks/QuartzCore.framework/QuartzCore"
Lclass_app: .asciz "NSApplication"
Lclass_string: .asciz "NSString"
Lclass_window: .asciz "NSWindow"
Lclass_layer: .asciz "CAMetalLayer"
Lclass_date: .asciz "NSDate"
Lclass_space: .asciz "NSColorSpace"
Lclass_object: .asciz "NSObject"
Lclass_ours: .asciz "RushWindowDelegate"
Lname_pair: .asciz "objc_allocateClassPair"
Lname_method: .asciz "class_addMethod"
Lname_register: .asciz "objc_registerClassPair"
Lsel_close: .asciz "windowWillClose:"
Lsel_away: .asciz "windowDidResignKey:"
Lsel_quit: .asciz "applicationShouldTerminate:"
Ltypes_event: .asciz "v@:@"
Ltypes_quit: .asciz "Q@:@"
Lmode: .asciz "kCFRunLoopDefaultMode"
Lgravity: .asciz "resizeAspect"
Lfilter: .asciz "nearest"
Lshow: .asciz "show"
Lvariable: .asciz "RUSH_WINDOW"
Lnot_main: .asciz "a window belongs to the task that runs main: open it there, and call next_frame and present there"
Ltext:
.ascii "#include <metal_stdlib>\nusing namespace metal;\n"
.ascii "kernel void show(device const uchar4 *p [[buffer(0)]], constant uint &w [[buffer(1)]], texture2d<float, access::write> t [[texture(0)]],\n"
.asciz "uint2 g [[thread_position_in_grid]]) { t.write(float4(p[ulong(g.y) * w + g.x]) / 255.0f, g); }\n"

.section __TEXT,__const
// Numbers of keys by their place on the keyboard, pairs, 255 = end
Lspecial:
.byte 123, K_LEFT, 124, K_RIGHT, 126, K_UP, 125, K_DOWN, 49, K_SPACE, 36, K_ENTER, 76, K_ENTER, 53, K_ESCAPE, 48, K_TAB, 255, 255
.p2align 3
Lbillion: .double 1000000000.0

// x0 = C string -> x0 = NSString, released by the pool
LOCAL Lstring
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    ADDRESS x0, Lclass_string
    bl Lclass
    ldr x2, [sp, #16]
    SEND string
    ldp x29, x30, [sp], #32
    ret

// The task fails unless this is the first thread of the process
LOCAL Lmain_only
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _pthread_main_np
    cbz w0, 1f
    ldp x29, x30, [sp], #16
    ret
1:  ADDRESS x0, Lnot_main
    bl _strlen
    mov x1, x0
    ADDRESS x0, Lnot_main
    bl _rt_panic
    brk #1

// Loads AppKit and makes what all windows share -> x0 = 0, or -2 when this computer cannot do it. x19 = Lapp, w20 = flags
LOCAL Lapp_open
    ENTER_10
    ldr x0, [x19, #APP]
    cbnz x0, 8f
    bl _rt__gpu_device
    cbz x0, 9f
    str x0, [x19, #APP_DEVICE]
    mov x21, x0
    bl Lobjc_open
    cbz x0, 9f
    ADDRESS x0, Lpath_core
    mov x1, #1
    bl _dlopen
    cbz x0, 9f
    ADDRESS x0, Lpath_app
    mov x1, #1
    bl _dlopen
    cbz x0, 9f
    mov x0, x21
    SEND queue
    str x0, [x19, #APP_QUEUE]
    cbz x0, 9f
    ADDRESS x0, Ltext
    bl Lstring
    mov x2, x0
    mov x3, #0
    mov x4, #0
    mov x0, x21
    SEND library
    cbz x0, 9f
    mov x22, x0
    ADDRESS x0, Lshow
    bl Lstring
    mov x2, x0
    mov x0, x22
    SEND function
    mov x23, x0
    mov x2, x0
    mov x3, #0
    mov x0, x21
    SEND pipeline
    str x0, [x19, #APP_PIPE]
    mov x24, x0
    mov x0, x23
    CALL_OBJC SELS_RELEASE
    mov x0, x22
    CALL_OBJC SELS_RELEASE
    cbz x24, 9f
    ADDRESS x0, Lmode
    bl Lstring
    CALL_OBJC SELS_RETAIN
    str x0, [x19, #APP_MODE]
    // A class of our own that hears when a window closes, loses the keyboard, or when somebody wants the program to end
    ADDRESS x1, Lname_pair
    mov x0, #-2
    bl _dlsym
    mov x25, x0
    ADDRESS x0, Lclass_object
    bl Lclass
    ADDRESS x1, Lclass_ours
    mov x2, #0
    blr x25
    cbz x0, 9f
    mov x22, x0
    ADDRESS x1, Lname_method
    mov x0, #-2
    bl _dlsym
    mov x25, x0
    ADDRESS x0, Lsel_close
    CALL_OBJC SELS_NAME
    mov x1, x0
    mov x0, x22
    adrp x2, Lon_close@PAGE
    add x2, x2, Lon_close@PAGEOFF
    ADDRESS x3, Ltypes_event
    blr x25
    ADDRESS x0, Lsel_away
    CALL_OBJC SELS_NAME
    mov x1, x0
    mov x0, x22
    adrp x2, Lon_away@PAGE
    add x2, x2, Lon_away@PAGEOFF
    ADDRESS x3, Ltypes_event
    blr x25
    ADDRESS x0, Lsel_quit
    CALL_OBJC SELS_NAME
    mov x1, x0
    mov x0, x22
    adrp x2, Lon_quit@PAGE
    add x2, x2, Lon_quit@PAGEOFF
    ADDRESS x3, Ltypes_quit
    blr x25
    ADDRESS x1, Lname_register
    mov x0, #-2
    bl _dlsym
    mov x25, x0
    mov x0, x22
    blr x25
    mov x0, x22
    SEND alloc
    SEND init
    str x0, [x19, #APP_DELEGATE]
    mov x23, x0
    ADDRESS x0, Lclass_app
    bl Lclass
    SEND shared
    cbz x0, 9f
    mov x22, x0
    cmp w20, #0
    cset x2, ne                         // 0 = a program with a place in the Dock, 1 = without
    SEND policy
    mov x0, x22
    mov x2, x23
    SEND set_delegate
    mov x0, x22
    SEND launched
    str x22, [x19, #APP]
8:  mov x0, #0
    LEAVE_10
    ret
9:  mov x0, #-2
    LEAVE_10
    ret

// rt_window_open(title, bytes, width, height) -> handle above 0; -1 = not the thread of main, -2 = no GPU or no AppKit, -3 = too many
// windows. The variable RUSH_WINDOW = quiet or hidden is for tests: a window that takes nothing from the person at the machine
FUNC rt_window_open
    PROBE_DEEP
    ENTER_10
    stp d8, d9, [sp, #-16]!
    mov x21, x0
    mov x22, x1
    scvtf d8, x2
    scvtf d9, x3
    bl _pthread_main_np
    mov w9, w0
    mov x0, #-1
    cbz w9, 99f
    ADDRESS x19, Lapp
    mov w20, #0
    ADDRESS x0, Lvariable
    bl _getenv
    cbz x0, 1f
    ldrb w9, [x0]
    cmp w9, #'q'
    cset w20, eq
    cmp w9, #'h'
    mov w10, #OPEN_HIDDEN
    csel w20, w10, w20, eq
1:  ADDRESS x23, Lwindows
    mov w24, #WINDOWS
    mov x9, #W_BYTES
2:  ldr x10, [x23, #W_USED]
    cbz x10, 3f
    add x23, x23, x9
    subs w24, w24, #1
    b.ne 2b
    mov x0, #-3
    b 99f
3:  add x0, x22, #1                     // the title with a zero behind it
    bl _malloc
    cbz x0, 91f
    mov x24, x0
    mov x1, x21
    mov x2, x22
    bl _memcpy
    strb wzr, [x24, x22]
    ldr x0, [x19, #APP]                 // the pool needs the language
    cbnz x0, 4f
    bl Lobjc_open
    cbz x0, 92f
4:  CALL_OBJC SELS_PUSH
    mov x25, x0
    bl Lapp_open
    cbnz x0, 93f
    mov x0, x23
    mov x1, #W_BYTES
    bl _bzero
    ADDRESS x0, Lclass_window
    bl Lclass
    SEND alloc
    movi d0, #0
    movi d1, #0
    fmov d2, d8
    fmov d3, d9
    mov x2, #STYLE
    mov x3, #2                          // drawn in memory first
    mov x4, #0
    SEND new_window
    cbz x0, 93f
    mov x26, x0
    str x0, [x23, #W_OBJECT]
    mov x2, #0
    SEND keep
    mov x0, x24
    bl Lstring
    cbz x0, 5f                          // no UTF-8
    mov x2, x0
    mov x0, x26
    SEND title
5:  mov x0, x26
    mov x2, #1
    SEND moved
    mov x0, x26
    ldr x2, [x19, #APP_DELEGATE]
    SEND set_delegate
    mov x0, x26
    SEND view
    str x0, [x23, #W_VIEW]
    mov x27, x0
    ADDRESS x0, Lclass_layer
    bl Lnew
    str x0, [x23, #W_LAYER]
    mov x28, x0
    ldr x2, [x19, #APP_DEVICE]
    SEND set_device
    mov x0, x28
    mov x2, #FORMAT_BGRA
    SEND set_format
    mov x0, x28
    mov x2, #0                          // a kernel writes it
    SEND framebuffer_only
    mov x0, x28
    mov x2, #2                          // no more pictures wait than needed: what is shown is new
    SEND drawables
    mov x0, x28
    mov x2, #1
    SEND opaque
    ADDRESS x0, Lgravity                // the whole picture, its shape stays
    bl Lstring
    mov x2, x0
    mov x0, x28
    SEND gravity
    ADDRESS x0, Lfilter                 // small pictures keep their pixels
    bl Lstring
    mov x2, x0
    mov x0, x28
    SEND magnify
    ADDRESS x0, Lclass_space
    bl Lclass
    SEND srgb
    SEND cg
    mov x2, x0
    mov x0, x28
    SEND set_space
    mov x0, x27
    mov x2, x28
    SEND set_layer
    mov x0, x27
    mov x2, #1
    SEND wants_layer
    mov x9, #1
    str x9, [x23, #W_USED]
    mov x0, x26
    SEND center
    cbnz w20, 6f
    mov x0, x26
    mov x2, #0
    SEND front
    ldr x0, [x19, #APP]
    mov x2, #1
    SEND activate
    b 7f
6:  tbnz w20, #1, 7f
    mov x0, x26
    SEND front_quiet
7:  mov x0, x26
    SEND pointer
    mov x0, x23
    bl Lmouse_at
    mov x0, x25
    CALL_OBJC SELS_POP
    mov x0, x24
    bl _free
    mov x0, x23
    b 99f
93: mov x0, x25
    CALL_OBJC SELS_POP
92: mov x0, x24
    bl _free
91: mov x0, #-2
99: ldp d8, d9, [sp], #16
    LEAVE_10
    ret

// x0 = our window, d0, d1 = a place from the bottom left corner: becomes the place of the mouse
LOCAL Lmouse_at
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    str x19, [sp, #16]
    stp d8, d9, [sp, #32]
    mov x19, x0
    fmov d8, d0
    fmov d9, d1
    ldr x0, [x19, #W_VIEW]
    SEND bounds
    fsub d3, d3, d9
    stp d8, d3, [x19, #W_MOUSE]
    ldp d8, d9, [sp, #32]
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// x0 = NSWindow -> x0 = our record, 0 = not ours
LOCAL Lfind
    cbz x0, 3f
    ADDRESS x9, Lwindows
    mov w10, #WINDOWS
    mov x11, #W_BYTES
1:  ldr x12, [x9, #W_USED]
    cbz x12, 2f
    ldr x12, [x9, #W_OBJECT]
    cmp x12, x0
    b.eq 4f
2:  add x9, x9, x11
    subs w10, w10, #1
    b.ne 1b
3:  mov x0, #0
    ret
4:  mov x0, x9
    ret

// ---- what the system tells us: x2 = message about a window ----------------------------------------------------------------------------
LOCAL Lon_close
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x0, x2
    SEND object
    bl Lfind
    cbz x0, 1f
    mov x9, #1
    str x9, [x0, #W_CLOSED]
1:  ldp x29, x30, [sp], #16
    ret

// Another window has the keyboard: we will not hear when the keys go up
LOCAL Lon_away
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x0, x2
    SEND object
    bl Lfind
    cbz x0, 1f
    add x0, x0, #W_HELD
    mov x1, #4 * KEYS
    bl _bzero
1:  ldp x29, x30, [sp], #16
    ret

// "Quit" closes the windows; the program ends its loop itself and writes what it has to
LOCAL Lon_quit
    ADDRESS x9, Lwindows
    mov w10, #WINDOWS
    mov x11, #W_BYTES
    mov x12, #1
1:  str x12, [x9, #W_CLOSED]
    add x9, x9, x11
    subs w10, w10, #1
    b.ne 1b
    mov x0, #0                          // not now
    ret

// ---- events ---------------------------------------------------------------------------------------------------------------------------------
// x19 = window, w0 = place of a key, w1 = its number: it goes down
LOCAL Lkey_down
    add x9, x19, #W_HELD
    ldr w10, [x9, w0, uxtw #2]
    cbnz w10, 1f                        // it was down
    str w1, [x9, w0, uxtw #2]
    ldr x10, [x19, #W_NPRESSED]
    cmp x10, #PRESSED_MOST
    b.hs 1f
    add x9, x19, #W_PRESSED
    str w1, [x9, x10, lsl #2]
    add x10, x10, #1
    str x10, [x19, #W_NPRESSED]
1:  ret

// x0 = NSString -> w0 = its first unit when it stands for a key or a text, else 0
LOCAL Lfirst_unit
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    cbz x0, 9f
    SEND length
    cbz x0, 9f
    ldr x0, [sp, #16]
    mov x2, #0
    SEND character
    and w0, w0, #0xFFFF
    cmp w0, #32
    b.lo 8f
    cmp w0, #127
    b.eq 8f
    mov w9, #0xF700                     // keys without a character: F1, page up
    sub w9, w0, w9
    cmp w9, #0x1FF
    b.ls 8f
9:  ldp x29, x30, [sp], #32
    ret
8:  mov w0, #0
    b 9b

// x20 = event, x19 = our window
LOCAL Lkey_event
    ENTER_6
    mov x0, x20
    SEND flags
    mov x21, x0
    mov x0, x20
    SEND key_code
    and w22, w0, #0xFFFF
    cmp w22, #127
    b.hi 9f
    tbz x21, #FLAG_COMMAND, 1f
    // Command with Q or W closes, everything else with it is none of our business
    mov x0, x20
    mov x2, #0
    SEND plain
    bl Lfirst_unit
    cmp w0, #'q'
    b.eq 11f
    cmp w0, #'w'
    b.ne 9f
11:
    mov x9, #1
    str x9, [x19, #W_CLOSED]
    b 9f
1:  ADDRESS x9, Lspecial
2:  ldrb w10, [x9], #1
    ldrb w1, [x9], #1
    cmp w10, #255
    b.eq 3f
    cmp w10, w22
    b.ne 2b
    b 4f
3:  mov x0, x20
    mov x2, #0
    SEND plain
    bl Lfirst_unit
    mov w1, w0
    cmp w0, #33
    b.lo 5f
4:  mov w0, w22
    bl Lkey_down
5:  tbnz x21, #FLAG_CONTROL, 9f
    mov x0, x20
    SEND characters
    mov x23, x0
    bl Lfirst_unit
    cbz w0, 9f
    mov x0, x23
    SEND utf8
    cbz x0, 9f
    mov x23, x0
    bl _strlen
    mov x2, x0
    ldr x9, [x19, #W_NTEXT]
    add x10, x9, x2
    cmp x10, #TEXT_MOST
    b.hi 9f
    str x10, [x19, #W_NTEXT]
    add x0, x19, #W_TEXT
    add x0, x0, x9
    mov x1, x23
    bl _memcpy
9:  LEAVE_6
    ret

// x0 = event: goes to the window it belongs to, and to AppKit
LOCAL Levent
    ENTER_6
    mov x20, x0
    SEND type
    mov x21, x0
    mov x0, x20
    SEND event_window
    bl Lfind
    mov x19, x0
    cbz x0, 8f
    sub x9, x21, #EVENT_KEY_DOWN
    cmp x9, #2
    b.hi 2f
    cbz x9, 11f
    cmp x9, #1
    b.eq 12f
    // Shift, Control and Alt
    mov x0, x20
    SEND flags
    mov x22, x0
    mov w23, #0
1:  add w9, w23, #FLAG_SHIFT
    lsr x9, x22, x9
    add w0, w23, #KEY_SHIFT
    add w1, w23, #K_SHIFT
    tbnz w9, #0, 13f
    add x9, x19, #W_HELD
    str wzr, [x9, w0, uxtw #2]
    b 14f
13: bl Lkey_down
14: add w23, w23, #1
    cmp w23, #3
    b.lo 1b
    b 8f
11: bl Lkey_event                       // AppKit does not see it: it would beep
    b 9f
12: mov x0, x20
    SEND key_code
    and w0, w0, #0xFFFF
    cmp w0, #127
    b.hi 9f
    add x9, x19, #W_HELD
    str wzr, [x9, w0, uxtw #2]
    b 9f
2:  cmp x21, #EVENT_WHEEL
    b.ne 3f
    mov x0, x20
    SEND delta
    ldr d1, [x19, #W_WHEEL]
    fadd d0, d0, d1
    str d0, [x19, #W_WHEEL]
    b 8f
3:  cmp x21, #EVENT_RIGHT_DRAGGED
    b.hi 8f
    mov x0, x20
    SEND place
    mov x0, x19
    bl Lmouse_at
    sub x9, x21, #EVENT_LEFT_DOWN
    cmp x9, #EVENT_RIGHT_UP - 1
    b.hi 8f
    lsr w10, w9, #1                     // 0 = left
    add w0, w10, #KEY_MOUSE
    add w1, w10, #K_MOUSE
    tbnz w9, #0, 4f
    // A click on the frame of the window is not one on the picture
    ldp d0, d1, [x19, #W_MOUSE]
    fcmp d1, #0.0
    b.lt 8f
    bl Lkey_down
    b 8f
4:  add x9, x19, #W_HELD
    str wzr, [x9, w0, uxtw #2]
8:  ADDRESS x9, Lapp
    ldr x0, [x9, #APP]
    mov x2, x20
    SEND send_event
9:  LEAVE_6
    ret

// rt_window_next(handle, out) -> 1 = there is a new frame, 0 = the window is closed. Sleeps until the screen takes the next picture;
// out: FRAME_* at the top of this file
FUNC rt_window_next
    PROBE_DEEP
    ENTER_10
    stp d8, d9, [sp, #-16]!
    mov x19, x0
    mov x20, x1
    bl Lmain_only
    ADDRESS x21, Lapp
    CALL_OBJC SELS_PUSH
    mov x22, x0
    ldr x0, [x19, #W_OBJECT]
    SEND screen
    cbz x0, 1f
    SEND rate
1:  mov x9, #60
    cmp x0, #0
    csel x0, x0, x9, gt
    scvtf d0, x0
    ADDRESS x9, Lbillion
    ldr d8, [x9]
    fdiv d0, d8, d0
    fcvtzs x9, d0
    sub x9, x9, x9, lsr #4              // a little early: present waits for the screen
    ldr x24, [x19, #W_LAST]
    add x24, x24, x9
    mov w25, #EVENTS_MOST
2:  ldr x9, [x19, #W_CLOSED]
    cbnz x9, 7f
    mov w0, #CLOCK_STEADY
    bl _clock_gettime_nsec_np
    subs x9, x24, x0
    csel x9, x9, xzr, gt
    scvtf d9, x9
    fdiv d9, d9, d8
    ADDRESS x0, Lclass_date
    bl Lclass
    fmov d0, d9
    SEND date
    mov x26, x0
    bl _rt_block_begin                  // others may use this processor meanwhile
    ldr x0, [x21, #APP]
    mov x2, #-1
    mov x3, x26
    ldr x4, [x21, #APP_MODE]
    mov x5, #1
    SEND next_event
    mov x26, x0
    bl _rt_block_end
    cbz x26, 3f
    mov x0, x26
    bl Levent
    subs w25, w25, #1
    b.ne 2b
3:  ldr x9, [x19, #W_CLOSED]
    cbnz x9, 7f
    // A frame
    mov w0, #CLOCK_STEADY
    bl _clock_gettime_nsec_np
    ldr x9, [x19, #W_LAST]
    str x0, [x19, #W_LAST]
    sub x10, x0, x9
    movz x11, #0x502B                   // the first one: 1/60 s
    movk x11, #0xFE, lsl #16
    cmp x9, #0
    csel x10, x10, x11, ne
    str x10, [x20, #FRAME_NS]
    ldr x0, [x19, #W_VIEW]
    SEND bounds
    fcvtzs x9, d2
    fcvtzs x10, d3
    stp x9, x10, [x20, #FRAME_WIDTH]
    ldp x9, x10, [x19, #W_MOUSE]
    stp x9, x10, [x20, #FRAME_MOUSE]
    ldr x9, [x19, #W_WHEEL]
    str x9, [x20, #FRAME_WHEEL]
    str xzr, [x19, #W_WHEEL]
    ldr x9, [x19, #W_NTEXT]
    str x9, [x20, #FRAME_NTEXT]         // rt_window_text gives it
    add x9, x20, #FRAME_KEYS
    add x10, x19, #W_HELD
    mov w11, #KEYS
    mov x12, #0
4:  ldr w13, [x10], #4
    cbz w13, 5f
    str x13, [x9], #8
    add x12, x12, #1
5:  subs w11, w11, #1
    b.ne 4b
    ldr x13, [x19, #W_NPRESSED]
    stp x12, x13, [x20, #FRAME_NDOWN]
    str xzr, [x19, #W_NPRESSED]
    add x10, x19, #W_PRESSED
    cbz x13, 7f
6:  ldr w14, [x10], #4
    str x14, [x9], #8
    subs x13, x13, #1
    b.ne 6b
7:  mov x0, x22
    CALL_OBJC SELS_POP
    ldr x9, [x19, #W_CLOSED]
    cmp x9, #0
    cset x0, eq
    ldp d8, d9, [sp], #16
    LEAVE_10
    ret

// rt_window_text(handle, out, room) -> bytes of what was typed since the last frame; UTF-8, whole characters. Called once for a frame
FUNC rt_window_text
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    ldr x9, [x0, #W_NTEXT]
    str xzr, [x0, #W_NTEXT]
    cmp x2, x9
    csel x2, x9, xzr, ge
    str x2, [sp, #16]
    add x9, x0, #W_TEXT
    mov x0, x1
    mov x1, x9
    bl _memcpy
    ldr x0, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// rt_window_present(handle, pixels, width, height) -> 1 = shown from where it lies, 2 = shown from a copy, 0 = not shown: the window is
// closed or the system had no place for a picture. Pixels are red, green, blue, alpha; nobody reads them any more when this returns
FUNC rt_window_present
    PROBE_DEEP
    ENTER_10
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, x3
    bl Lmain_only
    mov x23, #0
    ldr x9, [x19, #W_CLOSED]
    cbnz x9, 9f
    sub x9, x21, #1
    sub x10, x22, #1
    cmp x9, #PICTURE_MOST
    b.hs 9f
    cmp x10, #PICTURE_MOST
    b.hs 9f
    CALL_OBJC SELS_PUSH
    mov x24, x0
    scvtf d0, x21
    scvtf d1, x22
    ldp d2, d3, [x19, #W_WIDTH]
    fcmp d0, d2
    fccmp d1, d3, #0, eq
    b.eq 1f
    stp d0, d1, [x19, #W_WIDTH]
    ldr x0, [x19, #W_LAYER]
    SEND drawable_size
1:  bl _rt_block_begin                  // waits when the screen has enough pictures
    ldr x0, [x19, #W_LAYER]
    SEND next_drawable
    mov x25, x0
    cbz x0, 2f
    SEND texture
    mov x1, x25
    mov x2, x20
    mov x3, x21
    mov x4, x22
    bl _rt__window_paint
    mov x23, x0
2:  bl _rt_block_end
    mov x0, x24
    CALL_OBJC SELS_POP
9:  mov x0, x23
    LEAVE_10
    ret

// rt__window_paint(texture, drawable or 0, pixels, width, height) -> 1 = without a copy, 2 = with one, 0 = no memory. The rows of the
// picture are in the texture when this returns. Tests call it with a texture of their own
.private_extern _rt__window_paint
FUNC rt__window_paint
    ENTER_10
    sub sp, sp, #64
    mov x20, x0
    mov x21, x1
    mov x22, x2
    mov x23, x3
    mov x24, x4
    str w23, [sp, #48]
    ADDRESS x19, Lapp
    mul x9, x23, x24
    lsl x28, x9, #2                     // bytes
    // Whole pages around the picture; both processors read the same memory
    mov x27, #1
    and x25, x22, #0x3FFF
    mov x9, #COPY_BELOW
    cmp x28, x9
    b.lo 1f
    tst x22, #3
    b.ne 1f
    sub x2, x22, x25
    add x3, x25, x28
    mov x9, #0x3FFF
    add x3, x3, x9
    and x3, x3, #~0x3FFF
    mov x4, #0
    mov x5, #0
    ldr x0, [x19, #APP_DEVICE]
    SEND nocopy
    mov x26, x0
    cbnz x0, 2f
1:  mov x27, #2
    mov x25, #0
    mov x2, x22
    mov x3, x28
    mov x4, #0
    ldr x0, [x19, #APP_DEVICE]
    SEND copy
    mov x26, x0
    cbz x0, 9f
2:  ldr x0, [x19, #APP_QUEUE]
    SEND commands
    mov x28, x0
    SEND encoder
    mov x22, x0
    ldr x2, [x19, #APP_PIPE]
    SEND set_pipeline
    mov x0, x22
    mov x2, x26
    mov x3, x25
    mov x4, #0
    SEND set_buffer
    mov x0, x22
    add x2, sp, #48
    mov x3, #4
    mov x4, #1
    SEND set_bytes
    mov x0, x22
    mov x2, x20
    mov x3, #0
    SEND set_texture
    mov x9, #1
    stp x23, x24, [sp]
    str x9, [sp, #16]
    mov x10, #32
    stp x10, x9, [sp, #24]
    str x9, [sp, #40]
    mov x0, x22
    mov x2, sp
    add x3, sp, #24
    SEND dispatch
    mov x0, x22
    SEND end_encoding
    cbz x21, 3f
    mov x0, x28
    mov x2, x21
    SEND present
3:  mov x0, x28
    SEND commit
    cbz x21, 4f
    cmp x27, #1
    b.ne 5f
4:  mov x0, x28                         // the picture belongs to the program again
    SEND wait
5:  mov x0, x26
    CALL_OBJC SELS_RELEASE
    b 91f
9:  mov x27, #0
91: mov x0, x27
    mov sp, x29
    LEAVE_10
    ret

// rt_window_close(handle): the window goes away. From another thread it stays until the process ends
FUNC rt_window_close
    PROBE_DEEP
    ENTER_6
    mov x19, x0
    cmp x0, #0
    b.le 9f
    ldr x9, [x19, #W_USED]
    cbz x9, 9f
    bl _pthread_main_np
    cbz w0, 9f
    CALL_OBJC SELS_PUSH
    mov x20, x0
    ldr x21, [x19, #W_OBJECT]
    str xzr, [x19, #W_USED]
    mov x0, x21
    mov x2, #0
    SEND set_delegate
    mov x0, x21
    SEND close
    mov x0, x21
    CALL_OBJC SELS_RELEASE
    ldr x0, [x19, #W_LAYER]
    CALL_OBJC SELS_RELEASE
    mov x0, x20
    CALL_OBJC SELS_POP
9:  LEAVE_6
    ret
#endif
