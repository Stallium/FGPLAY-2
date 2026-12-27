//
//  filesystemImplApple.mm
//  Player
//
//  Created by ゾロアーク on 11/21/20.
//

#import <AppKit/AppKit.h>
#import <SDL_syswm.h>

#import <SDL_filesystem.h>

#include <unistd.h>

#import "filesystemImpl.h"
#import "util/exception.h"

#define PATHTONS(str) [NSFileManager.defaultManager stringWithFileSystemRepresentation:str length:strlen(str)]

#define NSTOPATH(str) [NSFileManager.defaultManager fileSystemRepresentationWithPath:str]

bool filesystemImpl::fileExists(const char *path) {
    @autoreleasepool{
        BOOL isDir;
        return  [NSFileManager.defaultManager fileExistsAtPath:PATHTONS(path) isDirectory: &isDir] && !isDir;
    }
}



std::string filesystemImpl::contentsOfFileAsString(const char *path) {
    @autoreleasepool {
        NSString *fileContents = [NSString stringWithContentsOfFile: PATHTONS(path)];
        if (fileContents == nil)
            throw Exception(Exception::NoFileError, "Failed to read file at %s", path);
        
        return std::string(fileContents.UTF8String);
    }
}


bool filesystemImpl::setCurrentDirectory(const char *path) {
    @autoreleasepool {
        if ([NSFileManager.defaultManager changeCurrentDirectoryPath: PATHTONS(path)])
            return true;

        /* Foundation may normalize a decomposed Unicode name before the
         * directory change. APFS can preserve the original representation,
         * so retry with the exact filesystem bytes supplied by the launcher. */
        return ::chdir(path) == 0;
    }
}

std::string filesystemImpl::getCurrentDirectory() {
    @autoreleasepool {
        return std::string(NSTOPATH(NSFileManager.defaultManager.currentDirectoryPath));
    }
}

static NSString *standardizeRelativePath(NSString *path) {
    NSString *slashPath = [path stringByReplacingOccurrencesOfString:@"\\"
                                                           withString:@"/"];
    NSMutableArray<NSString *> *normalizedComponents = [NSMutableArray array];

    for (NSString *component in slashPath.pathComponents) {
        if (component.length == 0 || [component isEqualToString:@"."])
            continue;

        if ([component isEqualToString:@".."]) {
            NSString *last = normalizedComponents.lastObject;
            if (last != nil && ![last isEqualToString:@".."])
                [normalizedComponents removeLastObject];
            else
                [normalizedComponents addObject:component];
            continue;
        }

        [normalizedComponents addObject:component];
    }

    if (normalizedComponents.count == 0)
        return @".";

    return [NSString pathWithComponents:normalizedComponents];
}

std::string filesystemImpl::normalizePath(const char *path, bool preferred, bool absolute) {
    @autoreleasepool {
        NSString *inputPath = PATHTONS(path);

        /*
         * NSURL makes a relative path absolute. Normally the cwd prefix below
         * turns it relative again, but macOS exposes the same temporary
         * directory as both /tmp and /private/tmp. In that case NSURL returns
         * /tmp/... while NSFileManager reports /private/tmp/..., the prefix
         * removal fails, and PhysFS is incorrectly asked for an absolute
         * virtual path such as /tmp/.../Data/Scripts.rxdata.
         *
         * A caller that requested a relative result must keep a syntactically
         * relative input relative. Normalize its components directly instead
         * of round-tripping through an absolute file URL.
         */
        if (!absolute && !inputPath.isAbsolutePath)
            return std::string(NSTOPATH(standardizeRelativePath(inputPath)));

        NSString *nspath = [NSURL fileURLWithPath: inputPath].URLByStandardizingPath.path;
        NSString *pwd = [NSString stringWithFormat:@"%@/", NSFileManager.defaultManager.currentDirectoryPath];
        if (!absolute) {
            nspath = [nspath stringByReplacingOccurrencesOfString:pwd withString:@""];
        }
        nspath = [nspath stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
        return std::string(NSTOPATH(nspath));
    }
}

std::string filesystemImpl::getDefaultGameRoot() {
    @autoreleasepool {
        NSString *p = [NSString stringWithFormat: @"%@/%s", NSBundle.mainBundle.bundlePath, "Contents/Game"];
        return std::string(NSTOPATH(p));
    }
}

NSString *getPathForAsset_internal(const char *baseName, const char *ext) {
    NSBundle *assetBundle = [NSBundle bundleWithPath:
                             [NSString stringWithFormat:
                              @"%@/%s",
                              NSBundle.mainBundle.resourcePath,
                              "Assets.bundle"
                             ]
                            ];
    
    if (assetBundle == nil)
        return nil;
    
    return [assetBundle pathForResource: @(baseName) ofType: @(ext)];
}

std::string filesystemImpl::getPathForAsset(const char *baseName, const char *ext) {
    @autoreleasepool {
        NSString *assetPath = getPathForAsset_internal(baseName, ext);
        if (assetPath == nil)
            throw Exception(Exception::NoFileError, "Failed to find the asset named %s.%s", baseName, ext);
        
        return std::string(NSTOPATH(getPathForAsset_internal(baseName, ext)));
    }
}

std::string filesystemImpl::contentsOfAssetAsString(const char *baseName, const char *ext) {
    @autoreleasepool {
        NSString *path = getPathForAsset_internal(baseName, ext);
        NSString *fileContents = [NSString stringWithContentsOfFile: path];
        
        // This should never fail
        if (fileContents == nil)
            throw Exception(Exception::MKXPError, "Failed to read file at %s", path.UTF8String);
        
        return std::string(fileContents.UTF8String);
    }
}

std::string filesystemImpl::getResourcePath() {
    @autoreleasepool {
        return std::string(NSTOPATH(NSBundle.mainBundle.resourcePath));
    }
}

std::string filesystemImpl::selectPath(SDL_Window *win, const char *msg, const char *prompt) {
    @autoreleasepool {
        NSOpenPanel *panel = [NSOpenPanel openPanel];
        panel.canChooseDirectories = true;
        panel.canChooseFiles = false;
        
        if (msg) panel.message = @(msg);
        if (prompt) panel.prompt = @(prompt);
        //panel.directoryURL = [NSURL fileURLWithPath:NSFileManager.defaultManager.currentDirectoryPath];
        
        NSWindow *parentWindow = nil;
        if (win != nullptr) {
            SDL_SysWMinfo windowinfo{};
            SDL_VERSION(&windowinfo.version);
            if (SDL_GetWindowWMInfo(win, &windowinfo)
                && windowinfo.subsystem == SDL_SYSWM_COCOA
                && windowinfo.info.cocoa.window != nil) {
                parentWindow = windowinfo.info.cocoa.window;
            }
        }

        if (parentWindow != nil) {
            [panel beginSheetModalForWindow:parentWindow completionHandler:^(NSModalResponse res){
                [NSApp stopModalWithCode:res];
            }];

            [NSApp runModalForWindow:parentWindow];

            // The window needs to be brought to the front again after the OpenPanel closes.
            [parentWindow makeKeyAndOrderFront:nil];
        } else if ([panel runModal] != NSModalResponseOK) {
            return std::string();
        }

        if (panel.URLs.count > 0)
            return std::string(NSTOPATH(panel.URLs[0].path));
        
        return std::string();
    }
}
