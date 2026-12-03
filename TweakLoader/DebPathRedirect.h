#import <Foundation/Foundation.h>

// Rewrites hardcoded absolute paths that deb-imported tweaks use to
// find their own resource bundles/frameworks (e.g.
void DebPathRedirectInit(NSString *globalTweakFolder, NSString *selectedTweakFolderPath);
