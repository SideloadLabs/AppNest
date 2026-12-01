//
//  main.m
//  LiveProcess
//
//  Created by Duy Tran on 3/5/25.
//

#import <dlfcn.h>
#import <UIKit/UIKit.h>
#import <mach-o/dyld.h>
#import "LiveProcessHandler.h"
#import "../LiveContainer/utils.h"
#import "../LiveContainer/LCDebugLog.h"
#import "../LiveContainer/Tweaks/Tweaks.h"
#import "../LiveContainerSwiftUI/MultitaskSupport/LCMultitaskXPCService.h"
#import "../SideStoreSupport/XPCServer.h"
#import "../LiveContainer/LivePlugInSupport/PrivateXPC.h"
#import "../LiveContainer/LivePlugInSupport/LivePlugInServer.h"
#import "../LiveContainer/LCSharedUtils.h"

@implementation LiveProcessHandler
static NSExtensionContext *extensionContext;
static NSDictionary *retrievedAppInfo;
+ (NSExtensionContext *)extensionContext {
    return extensionContext;
}

+ (NSDictionary *)retrievedAppInfo {
    return retrievedAppInfo;
}

+ (LiveProcessHandler *)sharedInstance {
    return extensionContext._principalObject;
}

- (void)beginRequestWithExtensionContext:(NSExtensionContext *)context {
    extensionContext = context;
    retrievedAppInfo = [context.inputItems.firstObject userInfo];
    // Return control to LiveContainerMain
    CFRunLoopStop(CFRunLoopGetMain());
}

- (void)initializeMultitaskEndpoint:(NSXPCListenerEndpoint *)endpoint {
    NSXPCConnection* connection = [[NSXPCConnection alloc] initWithListenerEndpoint:endpoint];
    connection.remoteObjectInterface = [NSXPCInterface interfaceWithProtocol:@protocol(LCMultitaskXPCServiceProtocol)];
    connection.interruptionHandler = ^{
        NSLog(@"LiveProcessHandler+Multitask: interrupted!!!");
    };
    [connection activate];
    self.server = [connection synchronousRemoteObjectProxyWithErrorHandler:^(NSError * _Nonnull error) {
        NSLog(@"synchronousRemoteObjectProxyWithErrorHandler encountered an error: %@", error.localizedDescription);
    }];
    self.connection = connection;
}
@end

extern int LiveContainerMain(int argc, char *argv[]);
static char **_envp, **_apple = NULL;
int LiveProcessMain(int argc, char *argv[]) {
    // See LCDebugLog.h. This is the multitask host process -- where
    // AppSceneViewController's keyboard-focus-deferring retries and the
    // ForceLandscapeMode letterbox logs actually happen.
    LCDebugLogInstall(@"liveprocess");
    // Let NSExtensionContext initialize, once it's done it will call CFRunLoopStop
    CFRunLoopRun();
    // Ensure app info is delivered
    NSDictionary *appInfo = LiveProcessHandler.retrievedAppInfo;
    NSCAssert(appInfo, @"Failed to retrieve app info");

    // Check if we received a request to execute a custom payload
    NSString *customPayloadDylib = appInfo[@"customPayloadDylib"];
    if(customPayloadDylib) {
        void *handle = dlopen(customPayloadDylib.fileSystemRepresentation, RTLD_LAZY);
        NSCAssert(handle != NULL, @"Failed to load custom payload dylib at path: %@ (%s)", customPayloadDylib, dlerror() ?: "unknown error");
        
        NSString *customPayloadEntry = appInfo[@"customPayloadEntry"];
        NSCAssert(customPayloadEntry, @"Missing customPayloadEntry");
        int (*payloadEntry)(int, char **, char **, char **) = dlsym(handle, customPayloadEntry.UTF8String);
        NSCAssert(payloadEntry != NULL, @"Missing custom payload entry %@: %s", customPayloadEntry, dlerror() ?: "unknown error");
        return payloadEntry(argc, argv, _envp, _apple);
    }
    
    NSLog(@"Retrieved app info: %@", appInfo);
    // Set LiveContainer's home path
    const char *lpHome = getenv("HOME");
    if(lpHome) setenv("LP_HOME_PATH", lpHome, 1);
    const char *overrideHomePath = [appInfo[@"lcHomePath"] fileSystemRepresentation];
    if(overrideHomePath) setenv("LC_HOME_PATH", overrideHomePath, 1);
    if([appInfo[@"debugMode"] boolValue]) {
        setenv("LC_DEBUG_MODE", "1", 1);
    }
    if([appInfo[@"debugStudioHosted"] boolValue]) {
        setenv("LC_DEBUG_STUDIO_HOSTED", "1", 1);
    }
    // Pass selected app info to user defaults
    NSUserDefaults *lcUserDefaults = NSUserDefaults.standardUserDefaults;
    [lcUserDefaults setObject:appInfo[@"hostFBSIdentityToken"] forKey:@"hostFBSIdentityToken"];
    [lcUserDefaults setObject:appInfo[@"hostUrlScheme"] forKey:@"hostUrlScheme"];
    [lcUserDefaults setObject:appInfo[@"launchAppUrlScheme"] forKey:@"launchAppUrlScheme"];
    [lcUserDefaults setObject:appInfo[@"selected"] forKey:@"selected"];
    [lcUserDefaults setObject:appInfo[@"selectedContainer"] forKey:@"selectedContainer"];
    
    bool access = false;
    NSArray* bookmarks = appInfo[@"bookmarks"];
    static NSMutableArray<NSURL *> *sActiveBookmarkedURLs = nil;
    sActiveBookmarkedURLs = [NSMutableArray array];
    NSMutableArray<NSURL *>* bookmarkedUrls = sActiveBookmarkedURLs;
    for(int i = 0; i < bookmarks.count; i++) {
        bool isStale = false;
        NSError* error = nil;
        NSURL *resolved = [NSURL URLByResolvingBookmarkData:bookmarks[i] options:0 relativeToURL:nil bookmarkDataIsStale:&isStale error:&error];
        if (resolved) {
            [bookmarkedUrls addObject:resolved];
            if ([resolved startAccessingSecurityScopedResource]) {
                access = true;
            }
        }
    }
    
    if ([appInfo[@"selected"] isEqualToString:@"builtinSideStore"]) {
        if(access && bookmarkedUrls.count > 0) {
            [lcUserDefaults setObject:bookmarkedUrls.firstObject.path forKey:@"specifiedSideStoreContainerPath"];
        }
        [LiveProcessSideStoreHandler initializeWithEndpoint:appInfo[@"endpoint"]];
    } else {
        [LiveProcessHandler.sharedInstance initializeMultitaskEndpoint:appInfo[@"endpoint"]];
    }

    
    return LiveContainerMain(argc, argv);
}

// this is our fake UIApplicationMain called from _xpc_objc_uimain (xpc_main)
__attribute__((visibility("default")))
int UIApplicationMain(int argc, char * argv[], NSString * principalClassName, NSString * delegateClassName) {
    return LiveProcessMain(argc, argv);
}

// NSExtensionMain will load UIKit and call UIApplicationMain, so we need to redirect it to our fake one
static void* (*orig_dlopen)(void* dyldApiInstancePtr, const char* path, int mode);
static void* hook_dlopen(void* dyldApiInstancePtr, const char* path, int mode) {
    const char *UIKitFrameworkPath = "/System/Library/Frameworks/UIKit.framework/UIKit";
    if(path && !strncmp(path, UIKitFrameworkPath, strlen(UIKitFrameworkPath))) {
        // switch back to original dlopen
        performHookDyldApi("dlopen", 2, (void**)&orig_dlopen, orig_dlopen);
        // FIXME: may be incompatible with jailbreak tweaks?
        return RTLD_MAIN_ONLY;
    } else {
        __attribute__((musttail)) return orig_dlopen(dyldApiInstancePtr, path, mode);
    }
}

extern int LivePlugInMain(int argc, char *argv[], char *envp[], char *apple[]);
// Extension entry point
int NSExtensionMain(int argc, char *argv[], char *envp[], char *apple[]) {
    xpc_object_t properties = launch_copy_extension_properties_for_pid(getpid());
    pid_t expectedHostPID = (properties && xpc_get_type(properties) == XPC_TYPE_DICTIONARY)
        ? (pid_t)xpc_dictionary_get_int64(properties, "XPCExtensionHostPID")
        : 0;

    if (expectedHostPID > 0) {
        NSString *appGroup = LCSharedUtils.appGroupID;

        NSString *service = LCLivePlugInServiceName(appGroup, expectedHostPID);
        mach_port_t port = MACH_PORT_NULL;
        kern_return_t status = bootstrap_look_up(bootstrap_port, service.UTF8String, &port);
        if (status == KERN_SUCCESS && MACH_PORT_VALID(port)) {
            mach_port_deallocate(mach_task_self(), port);
            return LivePlugInMain(argc, argv, envp, apple);
        }
    }
    
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wundeclared-selector"
    method_setImplementation(class_getInstanceMethod(NSClassFromString(@"NSXPCDecoder"), @selector(_validateAllowedClass:forKey:allowingInvocations:)), (IMP)hook_do_nothing);
#pragma clang diagnostic pop
    // hook dlopen UIKit
    performHookDyldApi("dlopen", 2, (void**)&orig_dlopen, hook_dlopen);
    // call the real one
    _envp = envp;
    _apple = apple;
    int (*orig_NSExtensionMain)(int argc, char * argv[]) = dlsym(RTLD_NEXT, "NSExtensionMain");
    return orig_NSExtensionMain(argc, argv);
}
