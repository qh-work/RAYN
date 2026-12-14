// Read the delivered file through the same ImageIO APIs used by macOS.
// No NSApplication, desktop changes, network access or full-size frame array.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

enum { FrameCount = 24, MaxThumbnail = 256 };

static BOOL fail(const char *reason) {
    fprintf(stderr, "FAIL RAYN-Lake.heic %s\n", reason);
    return NO;
}

static NSDictionary *readSchedule(CGImageSourceRef source, size_t primary) {
    CGImageMetadataRef metadata = CGImageSourceCopyMetadataAtIndex(source, primary, NULL);
    if (!metadata) return nil;
    CGImageMetadataTagRef tag = CGImageMetadataCopyTagWithPath(metadata, NULL, CFSTR("apple_desktop:h24"));
    CFRelease(metadata);
    if (!tag) return nil;
    NSString *uri = CFBridgingRelease(CGImageMetadataTagCopyNamespace(tag));
    id value = CFBridgingRelease(CGImageMetadataTagCopyValue(tag));
    CFRelease(tag);
    if (![uri isEqualToString:@"http://ns.apple.com/namespace/1.0/"] ||
        ![value isKindOfClass:[NSString class]]) return nil;

    NSData *bytes = [[NSData alloc] initWithBase64EncodedString:value options:0];
    if (bytes.length < 8 || memcmp(bytes.bytes, "bplist00", 8) != 0) return nil;
    NSPropertyListFormat format;
    id root = [NSPropertyListSerialization propertyListWithData:bytes options:NSPropertyListImmutable
                                                        format:&format error:NULL];
    if (![root isKindOfClass:[NSDictionary class]] || format != NSPropertyListBinaryFormat_v1_0) return nil;
    return root;
}

static BOOL number(id value, BOOL real) {
    // NSNumber also accepts plist booleans, which are not valid indices.
    return [value isKindOfClass:[NSNumber class]] &&
        CFGetTypeID((__bridge CFTypeRef)value) == CFNumberGetTypeID() &&
        CFNumberIsFloatType((__bridge CFNumberRef)value) == real;
}

static BOOL frameIndex(NSNumber *value) {
    return number(value, NO) && value.doubleValue >= 0 && value.doubleValue < FrameCount;
}

static BOOL checkSchedule(NSDictionary *schedule) {
    if (!schedule) return fail("missing or unreadable apple_desktop:h24 binary property list");
    NSArray *times = schedule[@"ti"];
    if (![times isKindOfClass:[NSArray class]] || times.count != FrameCount) return fail("expected 24 time entries");
    BOOL used[FrameCount] = {NO};
    double hours[FrameCount] = {0};
    double previous = -1;
    for (NSDictionary *entry in times) {
        if (![entry isKindOfClass:[NSDictionary class]] || !number(entry[@"t"], YES) ||
            !frameIndex(entry[@"i"])) return fail("invalid time or frame type in ti");
        double t = [entry[@"t"] doubleValue];
        NSUInteger i = [entry[@"i"] unsignedIntegerValue];
        if (used[i]) return fail("duplicate frame index in ti");
        if (!isfinite(t) || (previous < 0 && t != 0) || t <= previous || t >= 1)
            return fail("local times must increase from midnight and stay below 1");
        used[i] = YES;
        hours[i] = t * 24;
        previous = t;
    }
    // The primary image may have been moved to the front for Finder.
    // Resolve appearance indices against the schedule, not the array order.
    NSDictionary *appearance = schedule[@"ap"];
    if (![appearance isKindOfClass:[NSDictionary class]] || !frameIndex(appearance[@"l"]) ||
        !frameIndex(appearance[@"d"])) return fail("invalid light or dark appearance index");
    double light = hours[[appearance[@"l"] unsignedIntegerValue]];
    double dark = hours[[appearance[@"d"] unsignedIntegerValue]];
    if (light < 8 || light >= 17 || (dark >= 5 && dark < 20)) return fail("unexpected light or dark frame time");
    return YES;
}

static BOOL decodeFrame(CGImageSourceRef source, size_t index) {
    NSDictionary *properties = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, index, NULL));
    if ([properties[(__bridge NSString *)kCGImagePropertyPixelWidth] integerValue] != 5120 ||
        [properties[(__bridge NSString *)kCGImagePropertyPixelHeight] integerValue] != 2880) return NO;

    // Always derive the preview from this frame, ignoring embedded thumbnails.
    NSDictionary *options = @{
        (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (__bridge NSString *)kCGImageSourceShouldCacheImmediately: @YES,
        (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @(MaxThumbnail)
    };
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, index, (__bridge CFDictionaryRef)options);
    if (!image) return NO;
    BOOL sized = CGImageGetWidth(image) > 0 && CGImageGetWidth(image) <= MaxThumbnail &&
        CGImageGetHeight(image) > 0 && CGImageGetHeight(image) <= MaxThumbnail;
    // Force a draw even if the decoder defers work. An untouched buffer
    // or a fully transparent frame cannot serve as the wallpaper.
    unsigned char pixels[16 * 9 * 4] = {0};
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGBitmapInfo info = (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big;
    CGContextRef context = CGBitmapContextCreate(pixels, 16, 9, 8, 16 * 4, rgb, info);
    CGColorSpaceRelease(rgb);
    if (context) {
        CGContextDrawImage(context, CGRectMake(0, 0, 16, 9), image);
        CGContextRelease(context);
    }
    CGImageRelease(image);
    for (size_t i = 3; i < sizeof(pixels); i += 4) if (pixels[i]) return sized;
    return NO;
}

static BOOL checkFile(CGImageSourceRef source) {
    CFStringRef type = CGImageSourceGetType(source);
    if (!type || !(CFEqual(type, CFSTR("public.heic")) || CFEqual(type, CFSTR("public.heif"))))
        return fail("expected an HEIC image collection");
    if (CGImageSourceGetCount(source) != FrameCount) return fail("expected 24 images");
    size_t primary = CGImageSourceGetPrimaryImageIndex(source);
    if (primary != 0) return fail("primary image must be the first physical frame");
    if (!checkSchedule(readSchedule(source, primary))) return NO;
    for (size_t index = 0; index < FrameCount; index++) {
        @autoreleasepool {
            if (!decodeFrame(source, index)) {
                fprintf(stderr, "FAIL image %zu has wrong dimensions or cannot be decoded\n", index);
                return NO;
            }
        }
    }
    printf("ImageIO decoded all 24 5120x2880 frames as thumbnails and verified the h24 schedule.\n");
    return YES;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) {
            fprintf(stderr, "Usage: desktop-test path/to/RAYN-Lake.heic\n");
            return 2;
        }
        NSString *path = [NSString stringWithUTF8String:argv[1]];
        if (!path.length) return 2;
        NSDictionary *options = @{(__bridge NSString *)kCGImageSourceShouldCache: @NO};
        NSURL *url = [NSURL fileURLWithPath:path];
        CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, (__bridge CFDictionaryRef)options);
        if (!source) {
            fail("could not open the image source");
            return 1;
        }
        BOOL ok = checkFile(source);
        CFRelease(source);
        return ok ? 0 : 1;
    }
}
