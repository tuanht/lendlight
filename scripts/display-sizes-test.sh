#!/bin/sh
# Does System Settings show the iMac's five sizes for a virtual display?
# Run it in Terminal on the Mac that will send the picture (MacBook or mini).
# The iMac and the cable aren't needed:
#   sh display-sizes-test.sh
# Needs Apple's command line tools (xcode-select --install). No admin password.
# It adds a pretend 27-inch screen for up to 5 minutes, then removes it again.
# It uses private Apple classes. Run on an M1 Pro MacBook with macOS 27.0.1 on December 28, 2026.
set -e
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
trap 'exit 1' INT TERM
cat > "$dir/sizes.m" <<'OBJC'
#import <Cocoa/Cocoa.h>
#include <unistd.h>

// Private CoreGraphics classes. Names as listed in Chromium's virtual_display_mac_util.mm.
@interface CGVirtualDisplayDescriptor : NSObject
@property(nonatomic) unsigned int vendorID, productID, serialNum;
@property(nonatomic, strong) NSString *name;
@property(nonatomic) CGSize sizeInMillimeters;
@property(nonatomic) unsigned int maxPixelsWide, maxPixelsHigh;
@property(nonatomic, strong) dispatch_queue_t queue;
@end
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)rate;
@end
@interface CGVirtualDisplaySettings : NSObject
@property(nonatomic) unsigned int hiDPI;
@property(nonatomic, strong) NSArray *modes;
@end
@interface CGVirtualDisplay : NSObject
@property(nonatomic, readonly) unsigned int displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

static const unsigned int sizes[5][2] = {{1600, 900}, {2048, 1152}, {2560, 1440}, {2880, 1620}, {3200, 1800}};

static void wait_for(double seconds) {
    CFAbsoluteTime end = CFAbsoluteTimeGetCurrent() + seconds;
    while (CFAbsoluteTimeGetCurrent() < end) {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
        usleep(20000);
    }
}

// The Retina mode of this size, or NULL when macOS doesn't offer it for the desktop.
// The caller releases it.
static CGDisplayModeRef copy_retina_mode(CGDirectDisplayID display, size_t width, size_t height) {
    NSDictionary *options = @{(__bridge NSString *)kCGDisplayShowDuplicateLowResolutionModes : @YES};
    CFArrayRef modes = CGDisplayCopyAllDisplayModes(display, (__bridge CFDictionaryRef)options);
    if (!modes) return NULL;
    CGDisplayModeRef found = NULL;
    for (CFIndex i = 0; i < CFArrayGetCount(modes) && !found; i++) {
        CGDisplayModeRef mode = (CGDisplayModeRef)CFArrayGetValueAtIndex(modes, i);
        if (CGDisplayModeGetWidth(mode) == width && CGDisplayModeGetHeight(mode) == height &&
            CGDisplayModeGetPixelWidth(mode) == 2 * width && CGDisplayModeIsUsableForDesktopGUI(mode)) {
            found = CGDisplayModeRetain(mode);
        }
    }
    CFRelease(modes);
    return found;
}

static NSString *current_size(CGDirectDisplayID display) {
    CGDisplayModeRef mode = CGDisplayCopyDisplayMode(display);
    if (!mode) return @"unknown";
    NSString *text = [NSString stringWithFormat:@"%zu x %zu, drawn at %zu x %zu", CGDisplayModeGetWidth(mode),
        CGDisplayModeGetHeight(mode), CGDisplayModeGetPixelWidth(mode), CGDisplayModeGetPixelHeight(mode)];
    CGDisplayModeRelease(mode);
    return text;
}

static BOOL choose(CGDirectDisplayID display, CGDisplayModeRef mode) {
    CGDisplayConfigRef config;
    if (CGBeginDisplayConfiguration(&config) != kCGErrorSuccess) return NO;
    if (CGConfigureDisplayWithDisplayMode(config, display, mode, NULL) != kCGErrorSuccess) {
        CGCancelDisplayConfiguration(config);
        return NO;
    }
    if (CGCompleteDisplayConfiguration(config, kCGConfigureForSession) != kCGErrorSuccess) return NO;
    wait_for(2);
    CGDisplayModeRef now = CGDisplayCopyDisplayMode(display);
    BOOL ok = now && CGDisplayModeGetWidth(now) == CGDisplayModeGetWidth(mode) &&
        CGDisplayModeGetPixelWidth(now) == CGDisplayModeGetPixelWidth(mode);
    if (now) CGDisplayModeRelease(now);
    return ok;
}

// Creates the display, tries each size, and returns how many worked.
static int try_sizes(CGVirtualDisplay *__strong *result, unsigned int serial, unsigned int topWidth, unsigned int topHeight, BOOL *topWorks) {
    CGVirtualDisplayDescriptor *descriptor = [[NSClassFromString(@"CGVirtualDisplayDescriptor") alloc] init];
    descriptor.name = @"iMac";
    descriptor.vendorID = 0x3194;  // our own, never Apple's 0x610
    descriptor.productID = 0x0500;
    descriptor.serialNum = serial;
    descriptor.sizeInMillimeters = CGSizeMake(597, 336);
    descriptor.maxPixelsWide = 2 * topWidth;
    descriptor.maxPixelsHigh = 2 * topHeight;
    descriptor.queue = dispatch_get_main_queue();
    CGVirtualDisplay *screen = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:descriptor];
    NSMutableArray *modes = [NSMutableArray array];
    for (int i = 4; i >= 0; i--) {
        unsigned int w = i == 4 ? topWidth : sizes[i][0], h = i == 4 ? topHeight : sizes[i][1];
        [modes addObject:[[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:w height:h refreshRate:60]];
    }
    CGVirtualDisplaySettings *settings = [[NSClassFromString(@"CGVirtualDisplaySettings") alloc] init];
    settings.hiDPI = 1;
    settings.modes = modes;
    if (!screen || ![screen applySettings:settings]) return -1;
    wait_for(3);
    CGDirectDisplayID display = screen.displayID;
    if (CGDisplayIsInMirrorSet(display)) printf("Note: macOS mirrors this screen. Choose Extended Display for it in System Settings.\n");
    int working = 0;
    for (int i = 0; i < 5; i++) {
        size_t w = i == 4 ? topWidth : sizes[i][0], h = i == 4 ? topHeight : sizes[i][1];
        CGDisplayModeRef mode = copy_retina_mode(display, w, h);
        BOOL marked = mode && (CGDisplayModeGetIOFlags(mode) & 0x4);
        BOOL ok = mode && choose(display, mode);
        working += ok;
        printf("%4zu x %-4zu  %s%s\n", w, h, !mode ? "not offered" : ok ? "works" : "refused", marked ? ", marked as default" : "");
        fflush(stdout);
        if (mode) CGDisplayModeRelease(mode);
        if (i == 4) *topWorks = ok;
    }
    *result = screen;
    return working;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        if (!NSClassFromString(@"CGVirtualDisplay")) { printf("FAIL: this macOS has no virtual displays\n"); return 1; }
        CGVirtualDisplay *screen = nil;
        unsigned int topWidth = 3200, topHeight = 1800;
        BOOL topWorks = YES;
        int working;
        @autoreleasepool { working = try_sizes(&screen, 1, topWidth, topHeight, &topWorks); }
        if (!topWorks) {
            printf("\n3200 x 1800 isn't available on this Mac. Trying 3008 x 1692 as the largest size.\n");
            screen = nil;
            wait_for(3);
            topWidth = 3008, topHeight = 1692;
            @autoreleasepool { working = try_sizes(&screen, 2, topWidth, topHeight, &topWorks); }
        }
        if (working < 0) { printf("FAIL: macOS didn't create the screen\n"); return 1; }
        CGDirectDisplayID display = screen.displayID;
        CGDisplayModeRef standard = copy_retina_mode(display, 2560, 1440);
        if (standard) {
            choose(display, standard);
            CGDisplayModeRelease(standard);
        }
        printf("\n%s: %d of 5 sizes work\n\n", working == 5 ? "PASS" : "FAIL", working);
        printf("Now look yourself. Open System Settings > Displays and click the screen named iMac.\n"
               "  1. Is there a row of five pictures, from Larger Text to More Space?\n"
               "  2. Which size does it call Default?\n"
               "  3. Click each one. This window shows the change. The MacBook's own size must stay the same.\n"
               "Press Control-C when you're done. The screen goes away by itself after 5 minutes.\n\n");
        fflush(stdout);
        NSString *last = nil;
        for (int i = 0; i < 600; i++) {
            NSString *now = current_size(display);
            if (![now isEqualToString:last]) { printf("%s\n", now.UTF8String); fflush(stdout); }
            last = now;
            wait_for(0.5);
        }
    }
    return 0;
}
OBJC
xcrun clang -fobjc-arc -framework Cocoa -o "$dir/sizes" "$dir/sizes.m"
"$dir/sizes"
