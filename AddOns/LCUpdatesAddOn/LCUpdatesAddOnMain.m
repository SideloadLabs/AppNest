@import Foundation;
@import UIKit;
@import ObjectiveC;
#import "../../LiveContainerSwiftUI/Utilities/LCUITweakHelper.h"

__attribute__((constructor))
static void constructor(void) {
    // looked up at runtime, so the add-on needs no symbols from the host here
    Class helper = objc_getClass("LCUITweakHelper");
    [helper registerTabBarItem:^UIViewController *{
        Class entry = NSClassFromString(@"LCUpdatesAddOnEntry");
        return [entry performSelector:@selector(makeViewController)];
    } tag:@"updates" tabBarText:NSLocalizedString(@"lc.tabView.updates", nil) tabBarSystemImage:@"arrow.down.circle"];
}
