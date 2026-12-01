//
//  UIKitPrivate+MultitaskSupport.h
//  LiveContainer
//
//  Created by Duy Tran on 6/5/25.
//

#import <UIKit/UIKit.h>
#import "UIKitPrivate.h"

extern const UIApplication *UIApp;

// Forward-declared rather than imported from LiveContainer/utils.h or
// TweakLoader/utils.h (where the category is actually implemented): this
// header is included from multiple targets with different header search
// paths — notably LiveProcess, via LiveProcessHandler.h ->
// LCMultitaskXPCService.h -> here — and at least one of those targets never
// imports either utils.h. A plain interface re-declaration (matching what
// each target's own utils.h already declares) makes the signature visible
// here without coupling this header to one target's file layout.
@interface NSUserDefaults (LCForceLandscapeModeSharedDefaultsForwardDecl)
+ (instancetype)lcSharedDefaults;
@end

// Force Landscape Mode: single source of truth for the portrait-aspect
// constrained content rect within a given available area. This formula used
// to be hand-copied at four separate call sites across AppSceneViewController
// and DecoratedAppSceneViewController (initial scene settings, per-frame
// layout, the debounced settings-frame update, and the windowed/maximized
// resize path) — each written slightly differently (some against .frame,
// some against .bounds, some before/after dividing by scaleRatio). That kind
// of duplication is exactly what let the letterbox drift out of sync between
// windowed, maximized, and initial-launch states whenever only one copy got
// fixed. Every call site should route through this instead of recomputing it.
static inline CGRect LCLandscapeLetterboxedRect(CGRect availableBounds) {
    CGFloat availW = availableBounds.size.width;
    CGFloat availH = availableBounds.size.height;
    if (availW <= 0 || availH <= 0) return availableBounds;
    // Roughly a typical iPad portrait proportion (3:4), not a phone aspect
    // (9:16) -- this confines a portrait-only iPad app to its own natural
    // portrait shape, smaller and centered within the landscape tile, rather
    // than pretending to be a phone.
    CGFloat targetW = MIN(availW, availH * (3.0 / 4.0));
    CGFloat offsetX = availableBounds.origin.x + (availW - targetW) / 2.0;
    return CGRectMake(offsetX, availableBounds.origin.y, targetW, availH);
}

// appId scopes the check per app, since multitasking can have several guest
// apps active simultaneously — a single global flag would let one app's
// launch (or exit-triggered relaunch) silently flip this for every other
// app already running in a different tile. Each AppSceneViewController
// already knows its own bundleId, so callers should always pass that.
static inline BOOL LCForceLandscapeModeEnabled(NSString *appId) {
    NSString *normalizedAppId = appId;
    // Some multitask call sites end up passing the on-disk bundle folder
    // name (e.g. "com.example.App.app", note the trailing ".app") instead
    // of the plain bundle identifier the toggle was actually written under
    // (see LCAppModel.swift, which scopes the key by the plain
    // bundleIdentifier()). Real bundle identifiers never legitimately end
    // in ".app", so stripping it here means this lookup always matches the
    // key that was actually written, regardless of which form a given
    // caller happens to have on hand. Without this, the host side always
    // read back false even when the guest side correctly saw the toggle on.
    if ([normalizedAppId hasSuffix:@".app"]) {
        normalizedAppId = [normalizedAppId substringToIndex:normalizedAppId.length - 4];
    }
    NSString *key = [NSString stringWithFormat:@"LCForceLandscapeMode_%@", normalizedAppId ?: @""];
    return [NSUserDefaults.lcSharedDefaults boolForKey:key];
}

@interface LSResourceProxy : NSObject
    @property (setter=_setLocalizedName:,nonatomic,copy) NSString *localizedName;
@end

@interface LSBundleProxy : LSResourceProxy
@end

@interface LSApplicationProxy : LSBundleProxy
    @property(nonatomic, assign, readonly) NSString *bundleIdentifier;
    @property(nonatomic, assign, readonly) NSString *localizedShortName;
    @property(nonatomic, assign, readonly) NSString *primaryIconName;

    @property (nonatomic,readonly) NSString * applicationIdentifier;
    @property (nonatomic,readonly) NSString * applicationType;
    @property (nonatomic,readonly) NSArray * appTags;
    @property (getter=isLaunchProhibited,nonatomic,readonly) BOOL launchProhibited;
    @property (getter=isPlaceholder,nonatomic,readonly) BOOL placeholder;
    @property (getter=isRemovedSystemApp,nonatomic,readonly) BOOL removedSystemApp;
@end

@interface BSCornerRadiusConfiguration : NSObject
- (id)initWithTopLeft:(CGFloat)tl bottomLeft:(CGFloat)bl bottomRight:(CGFloat)br topRight:(CGFloat)tr;
@end

// BoardServices
@interface BSSettings : NSObject
@end

@interface BSTransaction : NSObject
- (void)addChildTransaction:(id)transaction;
- (void)begin;
- (void)setCompletionBlock:(dispatch_block_t)block;
@end

// FrontBoard

@class RBSProcessIdentity, FBProcessExecutableSlice, UIMutableApplicationSceneClientSettings, UIMutableScenePresentationContext, UIScenePresentationManager, _UIScenePresenter, _UIScenePresenterOwner, _UISceneEventDeferringHostComponent, _UISceneRelationshipManagementHostComponent, FBSSceneTransitionContext;

@interface FBApplicationProcessLaunchTransaction : BSTransaction
- (instancetype) initWithProcessIdentity:(RBSProcessIdentity *)identity executionContextProvider:(id)providerBlock;
- (void)_begin;
@end

@interface FBProcessExecutionContext : NSObject
@end

@interface FBMutableProcessExecutionContext : FBProcessExecutionContext

@property (nonatomic,copy) RBSProcessIdentity * identity;
@property (nonatomic,copy) NSArray * arguments;
@property (nonatomic,copy) NSDictionary * environment;
@property (nonatomic,retain) NSURL * standardOutputURL;
@property (nonatomic,retain) NSURL * standardErrorURL;
@property (assign,nonatomic) BOOL waitForDebugger;
@property (assign,nonatomic) BOOL disableASLR;
@property (assign,nonatomic) BOOL checkForLeaks;
@property (assign,nonatomic) long long launchIntent;
//@property (nonatomic,retain) id<FBProcessWatchdogProviding> watchdogProvider;
@property (nonatomic,copy) NSString * overrideExecutablePath;
//@property (nonatomic,retain) FBProcessExecutableSlice * overrideExecutableSlice;
@property (nonatomic,copy) id completion;
-(id)copyWithZone:(NSZone*)arg1 ;
@end

@interface FBSSceneIdentityToken : NSObject
- (NSString *)stringRepresentation;
@end

@interface FBSScene : NSObject
- (FBSSceneIdentityToken *)identityToken;
@end

@interface FBProcess : NSObject
- (id)name;
@end

@interface FBScene : NSObject
@property(nonatomic, assign, readonly) _UISceneRelationshipManagementHostComponent *_relationshipManagementHostComponent API_AVAILABLE(ios(17.4));
@property(nonatomic, readonly) id delegate;
- (NSString *)identifier;
- (FBSSceneIdentityToken *)identityToken;
- (FBProcess *)clientProcess;
- (UIScenePresentationManager *)uiPresentationManager;
- (void)updateSettings:(UIMutableApplicationSceneSettings *)settings withTransitionContext:(id)context completion:(id)completion;
- (void)updateSettingsWithBlock:(void(^)(UIMutableApplicationSceneSettings *settings))arg1;
- (void)_performUpdateWithoutActivation:(void (^)(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context))updateBlock;
- (void)updateSettingsWithTransitionBlock:(UIApplicationSceneTransitionContext *(^)(/* FBSMutableSceneSettings * */ id settings))transitionBlock;
- (void)addExtension:(Class)extension;
- (void)configureParameters:(void(^)(FBSMutableSceneParameters *parameters))parametersBlock;
- (id)ui_viewServiceComponent;// API_AVAILABLE(ios(26.0));
@end

@interface FBDisplayManager : NSObject
+ (instancetype)sharedInstance;
- (id)mainConfiguration;
@end

@interface FBSSceneClientIdentity : NSObject
+ (instancetype)identityForBundleID:(NSString *)bundleID;
+ (instancetype)identityForProcessIdentity:(RBSProcessIdentity *)identity;
+ (instancetype)localIdentity;
@end

@interface FBProcessManager : NSObject
+ (instancetype)sharedInstance;
- (FBProcessExecutionContext *)launchProcessWithContext:(FBMutableProcessExecutionContext *)context;
- (void)registerProcessForAuditToken:(audit_token_t)token;
@end

@interface FBSSceneSpecification : NSObject
+ (instancetype)specification;
@end

// RunningBoardServices
@interface RBSProcessIdentity : NSObject
+ (instancetype)identityForEmbeddedApplicationIdentifier:(NSString *)identifier;
+ (instancetype)identityForXPCServiceIdentifier:(NSString *)identifier;
@end

@interface RBSProcessPredicate
+ (instancetype)predicateMatchingIdentifier:(NSNumber *)pid;
@end

@interface RBSProcessHandle
@property(nonatomic, copy, readonly) RBSProcessIdentity *identity;
+ (instancetype)handleForPredicate:(RBSProcessPredicate *)predicate error:(NSError **)error;
- (audit_token_t)auditToken;
@end

@interface RBSTarget : NSObject
+ (instancetype)targetWithPid:(pid_t)pid environmentIdentifier:(NSString *)identifier;
+ (instancetype)targetWithPid:(pid_t)pid;
+ (instancetype)targetWithPid:(pid_t)pid environmentIdentifier:(NSString *)environmentIdentifier;
@end

@interface RBSDomainAttribute : NSObject
+ (instancetype)attributeWithDomain:(NSString *)domain name:(NSString *)name;
+ (instancetype)attributeWithDomain:(NSString *)domain name:(NSString *)name sourceEnvironment:(NSString *)env;
@end

@interface RBSAssertion : NSObject
- (instancetype)initWithExplanation:(NSString *)explanation target:(RBSTarget *)target attributes:(NSArray *)attributes;
- (BOOL)acquireWithError:(NSError **)error;
- (void)invalidate;
@end

@interface UIApplicationSceneSpecification : FBSSceneSpecification
- (NSArray<Class> *)defaultExtensions;
@end

@interface FBSSceneIdentity : NSObject
+ (instancetype)identityForIdentifier:(NSString *)id;
@end

// FBSSceneSettings
@interface UIApplicationSceneSettings(Multitask)
- (bool)isForeground;
- (CGRect)frame;
- (UIInterfaceOrientation)interfaceOrientation;
- (UIMutableApplicationSceneSettings *)mutableCopy;
@end

@interface FBScene (a)
- (UIApplicationSceneSettings*)settings;
- (UIApplicationSceneClientSettings*)clientSettings;
@end

@interface UIApplicationSceneClientSettings(Multitask)
- (BOOL)statusBarHidden;
- (BOOL)homeIndicatorAutoHidden;
@end

@interface UIMutableApplicationSceneSettings(Multitask)
@property(nonatomic, assign, readwrite) BOOL canShowAlerts;
@property(nonatomic, assign, readwrite) NSUInteger deactivationReasons;
@property(nonatomic, assign) BOOL deviceOrientationEventsEnabled;
@property(nonatomic, assign, readwrite) NSInteger interruptionPolicy;
@property(nonatomic, strong, readwrite) NSString *persistenceIdentifier;
@property (nonatomic, assign, readwrite) UIEdgeInsets peripheryInsets;
@property (nonatomic, assign, readwrite) UIEdgeInsets safeAreaInsetsPortrait, safeAreaInsetsPortraitUpsideDown, safeAreaInsetsLandscapeLeft, safeAreaInsetsLandscapeRight;
@property (nonatomic, assign, readwrite) UIEdgeInsets safeAreaEdgeInsets API_AVAILABLE(ios(19.0));
@property(assign, nonatomic, readwrite) UIUserInterfaceStyle userInterfaceStyle;
@property(assign, nonatomic, readwrite) UIDeviceOrientation deviceOrientation;
@property (nonatomic, strong, readwrite) BSCornerRadiusConfiguration *cornerRadiusConfiguration;
@property (assign,nonatomic) CGRect statusBarAvoidanceFrame;
@property (assign,nonatomic) double statusBarHeight;
@property (assign,nonatomic, getter=isForeground) bool foreground;
- (id)displayConfiguration;
- (CGRect)frame;
- (NSMutableSet *)ignoreOcclusionReasons;
- (void)setDisplayConfiguration:(id)c;
- (void)setForeground:(BOOL)f;
- (void)setFrame:(CGRect)frame;
- (void)setLevel:(NSInteger)level;
- (void)setStatusBarDisabled:(BOOL)disabled;
- (void)setInterfaceOrientation:(UIInterfaceOrientation)o;
- (BSSettings *)otherSettings;
@end

@interface FBSSceneParameters(Multitask)
+ (instancetype)parametersForSpecification:(FBSSceneSpecification *)spec;
- (void)updateClientSettingsWithBlock:(void(^)(UIMutableApplicationSceneClientSettings *clientSettings))block;
- (void)updateSettingsWithBlock:(void(^)(UIMutableApplicationSceneSettings *settings))block;
@end

@interface FBSMutableSceneDefinition : NSObject
@property(nonatomic, copy) FBSSceneClientIdentity *clientIdentity;
@property(nonatomic, copy) FBSSceneIdentity *identity;
@property(nonatomic, copy) FBSSceneSpecification *specification;
+ (instancetype)definition;
@end

@interface FBSceneManager : NSObject
+ (instancetype)sharedInstance;
- (FBScene *)createSceneWithDefinition:(id)def initialParameters:(id)params;
-(void)destroyScene:(id)arg1 withTransitionContext:(id)arg2 ;
- (FBScene *)sceneFromIdentityTokenStringRepresentation:(NSString *)token;
@end

@interface FBSSceneSettingsDiff : NSObject
- (UIMutableApplicationSceneSettings *)settingsByApplyingToMutableCopyOfSettings:(UIApplicationSceneSettings *)settings ;
@end

// UIKit
@protocol _UISceneSettingsDiffAction<NSObject>
@required
- (void)_performActionsForUIScene:(UIScene *)scene withUpdatedFBSScene:(id)fbsScene settingsDiff:(FBSSceneSettingsDiff *)diff fromSettings:(id)settings transitionContext:(id)context lifecycleActionType:(uint32_t)actionType;
@end

API_AVAILABLE(ios(17.0))
@interface _UIFluidSliderInteraction : NSObject
@end

@interface UIImage(internal)
+ (instancetype)_applicationIconImageForBundleIdentifier:(NSString *)bundleID format:(NSInteger)format scale:(CGFloat)scale;
@end

@interface UIWindow (Private)
- (instancetype)_initWithFrame:(CGRect)frame attached:(BOOL)attached;
- (void)orderFront:(id)arg1;
@end

@interface _UIRootWindow : UIWindow
@end

@interface UIScreen (Private)
- (CGRect)_referenceBounds;
- (id)displayConfiguration;
@end

@interface UIScenePresentationBinder : NSObject
- (void)addScene:(id)scene;
@end

@interface UIScenePresentationManager : NSObject {
    id _keyboardProxyLayerManager;
    id _scene;
    _UIScenePresenterOwner *_scenePresenterOwner;
};
- (instancetype)_initWithScene:(FBScene *)scene;
- (_UIScenePresenter *)createPresenterWithIdentifier:(NSString *)identifier;
- (_UIScenePresenter *)_presenterWithIdentifier:(NSString *)identifier;
@end

@interface _UIScenePresenterOwner : NSObject
- (instancetype)initWithScenePresentationManager:(UIScenePresentationManager *)manager context:(FBScene *)scene;
- (_UIScenePresenter *)activePrioritizedPresenter;
@end

@interface _UIScenePresentationView : UIView
//- (instancetype)initWithPresenter:(_UIScenePresenter *)presenter;
@end

@interface _UIScenePresenter : NSObject
@property (nonatomic, copy, readonly) NSString *identifier;
@property (nonatomic, assign, readonly) _UIScenePresentationView *presentationView;
@property(nonatomic, assign, readonly) FBScene *scene;
- (instancetype)initWithOwner:(_UIScenePresenterOwner *)manager identifier:(NSString *)scene sortContext:(NSNumber *)context;
- (void)modifyPresentationContext:(void(^)(UIMutableScenePresentationContext *context))block;
- (BOOL)isActive;
- (void)activate;
- (void)deactivate;
- (void)invalidate;
@end

@interface UIRootWindowScenePresentationBinder : UIScenePresentationBinder
- (instancetype)initWithPriority:(int)pro displayConfiguration:(id)c;
@end

@interface UIScenePresentationContext : NSObject
- (UIScenePresentationContext *)_initWithDefaultValues;
@end

@interface _UISceneLayerHostContainerView : UIView
- (instancetype)initWithScene:(FBScene *)scene debugDescription:(NSString *)desc;
- (void)_setPresentationContext:(UIScenePresentationContext *)context;
@end

@interface UIScene(Private)
- (void)_registerSettingsDiffActionArray:(NSArray<id<_UISceneSettingsDiffAction>> *)array forKey:(NSString *)key;
- (void)_unregisterSettingsDiffActionArrayForKey:(NSString *)key;
@end

@interface UIApplication()
- (void)launchApplicationWithIdentifier:(NSString *)identifier suspended:(BOOL)suspended;
@end

@interface UIMutableScenePresentationContext : UIScenePresentationContext
@property(nonatomic, assign) NSUInteger appearanceStyle;
@end
@interface UIMutableScenePresentationContext(LiveContainerHooks)
- (void)_setVisibilityPropagationEnabled:(BOOL)enabled;
@end

@interface UIViewController(Private)
- (void)viewDidMoveToWindow:(UIWindow *)window shouldAppearOrDisappear:(BOOL)appear;
@end

@protocol BSServiceConnectionEndpointInjectorConfiguring
@required
- (void)setAdditionalAttributes:(NSArray *)arg1;
- (void)setDomain:(NSString *)arg1;
- (void)setInheritingEnvironment:(NSString *)arg1;
- (void)setInstance:(NSString *)arg1;
- (void)setService:(NSString *)arg1;
- (void)setTarget:(id)arg1;
@end

@interface BSServiceConnectionEndpointInjector : NSObject
+ (instancetype)injectorWithConfigurator:(void (^)(id<BSServiceConnectionEndpointInjectorConfiguring>))configurator;
- (void)invalidate;
@end

@interface RBSEndowmentGrant : NSObject
+ (instancetype)grantWithNamespace:(NSString *)ns endowment:(id)endowment;
@end
@interface RBSHereditaryGrant : NSObject
+ (instancetype)grantWithNamespace:(NSString *)ns sourceEnvironment:(NSString *)source attributes:(id)attrs;
@end

@interface UIKBArbiterClientFocusContext : NSObject
- (FBSSceneIdentityToken *)sceneIdentity;
@end

@protocol UIKeyboardArbitration <NSObject>
- (void)focusApplicationWithProcessIdentifier:(int)pid context:(UIKBArbiterClientFocusContext *)context stealingKeyboard:(BOOL)steal onCompletion:(void (^)(BOOL success))completion;
@end

@interface _UIRemoteKeyboards : NSObject
+ (instancetype)sharedRemoteKeyboards;
- (id<UIKeyboardArbitration>)proxy;
- (void)startConnection;
@end

@interface UIScene(Private2)
- (FBSScene *)_FBSScene;
@end

@interface _UIVisibilityPropagationInteraction : NSObject
+ (instancetype)interactionWithPID:(pid_t)pid environmentIdentifier:(id)identifier;
- (void)_setVisibilityPropagationEnabled:(uint64_t)enabled;
@end

@interface _UIKeyboardChangedInformation : NSObject
- (NSString *)sourceSceneIdentityString;
@end

@interface _UISceneRelationshipManagementHostComponent : NSObject {
    @public _UIScenePresenter *_prioritizedPresenter;
};
@end

/// The following private API is used to properly configure keyboard focus for iOS 17.4+
API_AVAILABLE(ios(17.4))
@interface _UISceneHostingControllerAdvancedConfiguration : NSObject
@property(retain, nonatomic) UIApplicationSceneSpecification *sceneSpecification;
@property(retain, nonatomic) NSOrderedSet *additionalExtensions API_AVAILABLE(ios(18.0));
- (instancetype)initWithProcessIdentity:(RBSProcessIdentity *)identity;
@end

API_AVAILABLE(ios(17.0))
@interface _UISceneHostingView : UIView
- (id)_remoteSheetProvider;
- (_UIScenePresenter *)_scenePresenter;
- (void)_applyOverridesToHostedSceneSettings:(UIMutableApplicationSceneSettings *)settings;
- (void)applyViewGeometryToSettings:(UIMutableApplicationSceneSettings *)settings API_AVAILABLE(ios(19.0));
@end
// Keep the class available on all versions for quick null check
@interface _UISceneHostingController : NSObject
- (instancetype)initWithAdvancedConfiguration:(_UISceneHostingControllerAdvancedConfiguration *)config API_AVAILABLE(ios(17.4));
//- (instancetype)initWithProcessIdentity:(RBSProcessIdentity *)identity sceneSpecification:(FBSSceneSpecification *)spec API_AVAILABLE(ios(17.0));
- (_UISceneEventDeferringHostComponent *)_eventDeferringComponent API_AVAILABLE(ios(17.4));
- (_UISceneHostingView *)sceneView API_AVAILABLE(ios(17.0));
- (UIViewController *)sceneViewController; // API_AVAILABLE(ios(17.0))
- (void)invalidate; // API_AVAILABLE(ios(17.0))
@end

API_AVAILABLE(ios(17.4)) // 17.0
// iOS 17.0-26.x the class was named _UISceneHostingEventDeferringHostComponent
@interface _UISceneEventDeferringHostComponent : NSObject
@property(nonatomic) NSInteger grantBehavior API_AVAILABLE(ios(27.0));
@property(nonatomic) NSInteger selectionRequestBehavior API_AVAILABLE(ios(27.0));
//@property(nonatomic) BOOL maintainHostFirstResponderWhenClientWantsKeyboard;
//@property(nonatomic) BOOL requestEventDeferralForAllFirstResponderChanges;
- (void)setFirstResponderTrackingSelectionPath:(UIViewController *)path API_AVAILABLE(ios(27.0));
@end

// Not really private ones
UIEdgeInsets LCUIEdgeInsetsRotateToOrientation(UIEdgeInsets insets, UIInterfaceOrientation orientation);
void UIKitFixesInit(void);
