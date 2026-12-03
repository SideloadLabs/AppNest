//  LCDebugLog.h AppNest  On-device debug logging, no Mac/Console.app required. NSLog() output goes to
// stdout/stderr; without a debugger or Console.app attached (the normal situation for a sideloaded
#import <Foundation/Foundation.h>
#import "LCSharedUtils.h"

NS_ASSUME_NONNULL_BEGIN

static NSString *const kLCDebugLogDirectoryName = @"AppNestDebugLogs";

static inline NSURL *LCDebugLogDirectory(void) {
    // NSClassFromString, not a direct [LCSharedUtils ...] send: LCSharedUtils.m is only compiled into the main
    // LiveContainer app target, but this header is also included from TweakLoader and LiveProcess,
    NSURL *base = [NSClassFromString(@"LCSharedUtils") appGroupPath];
    NSURL *dir = [base URLByAppendingPathComponent:kLCDebugLogDirectoryName isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

static inline NSURL *LCDebugLogFileURL(NSString *tag) {
    return [LCDebugLogDirectory() URLByAppendingPathComponent:[NSString stringWithFormat:@"%@.log", tag]];
}

// Caps each log file at ~4MB so a chatty run (e.g. the per-frame CADisplayLink
// letterbox enforcement logging) can't quietly eat device storage.
static inline void LCDebugLogTruncateIfNeeded(NSURL *fileURL) {
    static const unsigned long long kMaxBytes = 4 * 1024 * 1024;
    NSNumber *size = nil;
    [fileURL getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    if (size.unsignedLongLongValue <= kMaxBytes) return;
    NSData *data = [NSData dataWithContentsOfURL:fileURL];
    if (!data || data.length <= kMaxBytes) return;
    NSData *tail = [data subdataWithRange:NSMakeRange(data.length - kMaxBytes, kMaxBytes)];
    [tail writeToURL:fileURL atomically:YES];
}

// Reads the user-facing "Debug Log" toggle (Settings > Debug Log) directly out of the shared app-group
// defaults, by suite name -- not via LCUtils.appGroupUserDefault or lcSharedDefaults, since neither
static inline BOOL LCDebugLogEnabled(void) {
    NSString *suite = [NSClassFromString(@"LCSharedUtils") appGroupID];
    NSUserDefaults *defaults = suite ? [[NSUserDefaults alloc] initWithSuiteName:suite] : nil;
    if (!defaults || [defaults objectForKey:@"LCDebugLogEnabled"] == nil) return YES;
    return [defaults boolForKey:@"LCDebugLogEnabled"];
}

static inline void LCDebugLogInstall(NSString *tag) {
    // Process-wide, not per-translation-unit: this header is #included separately into LCBootstrap.m,
    // TweakLoader.m, and LiveProcess/main.m, each of which gets its own copy of any `static` variable
    if (getenv("LCDebugLogTag") != NULL) return;
    setenv("LCDebugLogTag", tag.UTF8String, 1);

    // Checked after the guard above (so a disabled run still "claims" the process and later calls in the same
    // process stay no-ops), but before ever touching stdout/stderr: when the setting is off, leave
    if (!LCDebugLogEnabled()) return;

    NSURL *fileURL = LCDebugLogFileURL(tag);
    LCDebugLogTruncateIfNeeded(fileURL);

    const char *path = fileURL.path.UTF8String;
    if (!path) return;

    // Redirect both -- some NSLog configurations favor one or the other.
    if (!freopen(path, "a+", stdout)) return;
    if (!freopen(path, "a+", stderr)) return;
    // Line-buffered so a crash immediately after a log line doesn't lose it
    // sitting in an unflushed buffer.
    setvbuf(stdout, NULL, _IOLBF, 0);
    setvbuf(stderr, NULL, _IOLBF, 0);

    fprintf(stderr, "\n----- LCDebugLog: \"%s\" process started -----\n", tag.UTF8String);
}

NS_ASSUME_NONNULL_END
