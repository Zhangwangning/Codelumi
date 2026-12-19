//
//  WidgetTransparency.mm
//  CodelumiWidget
//
//  在小组件扩展进程里，把 WidgetKit 返回给宿主的描述符改成透明背景。
//  做法来自 fangjunyu1/ClearAndBlurredWidgets：重编码 DescriptorFetchResult，
//  修改其中的 CHSWidgetDescriptor，再按真实类解码回去。
//  所有私有类/方法都按字符串查，系统改名时原样放行。
//

#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSString *const kCodelumiWidgetGroup = @"group.com.jikezhang.codelumi";

static void CodelumiWidgetDiag(NSString *key, id value) {
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:kCodelumiWidgetGroup];
    if (defaults == nil || value == nil) { return; }
    [defaults setObject:value forKey:key];
}

static NSUInteger CodelumiBackgroundStyle(void) {
    // 1 = 真正透明。玻璃材质由组件内容自己绘制，不依赖仅在建组件时
    // 获取一次的宿主描述符，这样开关可以即时生效。
    return 1;
}

// 与系统里 WidgetKit.DescriptorFetchResult 的编码字段一一对应：
// activityDescriptors / controlDescriptors / widgetDescriptors。
@interface CodelumiDescriptorFetchResult : NSObject <NSSecureCoding> {
    NSArray *_activityDescriptors;
    NSArray *_controlDescriptors;
    NSArray *_widgetDescriptors;
}
@end

@implementation CodelumiDescriptorFetchResult

+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super init];
    if (self == nil) { return nil; }

    Class base = objc_lookUpClass("CHSBaseDescriptor");
    Class control = objc_lookUpClass("CHSControlDescriptor");
    Class widget = objc_lookUpClass("CHSWidgetDescriptor");

    NSMutableSet *activityClasses = [NSMutableSet setWithObject:NSArray.class];
    NSMutableSet *controlClasses = [NSMutableSet setWithObject:NSArray.class];
    NSMutableSet *widgetClasses = [NSMutableSet setWithObject:NSArray.class];
    if (base != Nil) {
        [activityClasses addObject:base];
        [controlClasses addObject:base];
        [widgetClasses addObject:base];
    }
    if (control != Nil) { [controlClasses addObject:control]; }
    if (widget != Nil) { [widgetClasses addObject:widget]; }

    _activityDescriptors = [[coder decodeObjectOfClasses:activityClasses
                                                 forKey:@"activityDescriptors"] copy];
    _controlDescriptors = [[coder decodeObjectOfClasses:controlClasses
                                                forKey:@"controlDescriptors"] copy];
    NSArray *widgetDescriptorList = [coder decodeObjectOfClasses:widgetClasses
                                                         forKey:@"widgetDescriptors"];

    NSMutableArray *patched = [NSMutableArray arrayWithCapacity:widgetDescriptorList.count];
    SEL kindSel = sel_registerName("kind");
    SEL backgroundRemovableSel = sel_registerName("setBackgroundRemovable:");
    SEL transparentSel = sel_registerName("setTransparent:");
    SEL backgroundStyleSel = sel_registerName("setPreferredBackgroundStyle:");

    for (id descriptor in widgetDescriptorList) {
        NSString *kind = nil;
        if ([descriptor respondsToSelector:kindSel]) {
            kind = ((id (*)(id, SEL))objc_msgSend)(descriptor, kindSel);
        }
        BOOL isOurWidget = [kind isKindOfClass:NSString.class]
            && [kind isEqualToString:@"CodelumiV2List"];
        if (!isOurWidget) {
            [patched addObject:descriptor];
            continue;
        }

        id mutableDescriptor = [descriptor mutableCopy];
        if ([mutableDescriptor respondsToSelector:backgroundRemovableSel]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(mutableDescriptor,
                                                    backgroundRemovableSel, YES);
        }
        if ([mutableDescriptor respondsToSelector:transparentSel]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(mutableDescriptor,
                                                    transparentSel, YES);
        }
        if ([mutableDescriptor respondsToSelector:backgroundStyleSel]) {
            ((void (*)(id, SEL, NSUInteger))objc_msgSend)(mutableDescriptor,
                                                          backgroundStyleSel,
                                                          CodelumiBackgroundStyle());
        }
        [patched addObject:mutableDescriptor];
    }

    _widgetDescriptors = [patched copy];
    CodelumiWidgetDiag(@"codelumi.diag.widget.lastPatched", @(patched.count));
    CodelumiWidgetDiag(@"codelumi.diag.widget.at", [NSDate date]);
    CodelumiWidgetDiag(@"codelumi.diag.widget.style", @(CodelumiBackgroundStyle()));
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_activityDescriptors forKey:@"activityDescriptors"];
    [coder encodeObject:_controlDescriptors forKey:@"controlDescriptors"];
    [coder encodeObject:_widgetDescriptors forKey:@"widgetDescriptors"];
}

@end

// 把原 fetchResult 重新编码，替换 widgetDescriptors，再按 WidgetKit 的真实类解码。
// 这是参考实现验证过的路径：直接改原对象可能被宿主缓存的编码视图盖掉。
static id CodelumiPatchedFetchResult(id fetchResult) {
    if (fetchResult == nil) { return nil; }

    @try {
        NSError *error = nil;

        NSKeyedArchiver *archiver1 = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
        [fetchResult encodeWithCoder:archiver1];
        NSData *data1 = archiver1.encodedData;

        NSKeyedUnarchiver *unarchiver1 =
            [[NSKeyedUnarchiver alloc] initForReadingFromData:data1 error:&error];
        if (unarchiver1 == nil || error != nil) { return fetchResult; }
        CodelumiDescriptorFetchResult *patchedResult =
            [[CodelumiDescriptorFetchResult alloc] initWithCoder:unarchiver1];
        if (patchedResult == nil) { return fetchResult; }

        NSKeyedArchiver *archiver2 = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
        [patchedResult encodeWithCoder:archiver2];
        NSData *data2 = archiver2.encodedData;

        NSKeyedUnarchiver *unarchiver2 =
            [[NSKeyedUnarchiver alloc] initForReadingFromData:data2 error:&error];
        if (unarchiver2 == nil || error != nil) { return fetchResult; }

        Class realClass = objc_lookUpClass("_TtC9WidgetKit21DescriptorFetchResult");
        if (realClass == Nil) { return fetchResult; }
        id encodedResult = [(id)[realClass alloc] initWithCoder:unarchiver2];
        return encodedResult ?: fetchResult;
    } @catch (__unused NSException *exception) {
        return fetchResult;
    }
}

static IMP CodelumiOriginalGetAll = NULL;
static IMP CodelumiOriginalGetCurrent = NULL;

static void CodelumiGetAll(id self, SEL _cmd, void (^completion)(id)) {
    if (CodelumiOriginalGetAll == NULL) { return; }
    ((void (*)(id, SEL, void (^)(id)))CodelumiOriginalGetAll)(self, _cmd, ^(id result) {
        completion(CodelumiPatchedFetchResult(result));
    });
}

static void CodelumiGetCurrent(id self, SEL _cmd, void (^completion)(id)) {
    if (CodelumiOriginalGetCurrent == NULL) { return; }
    ((void (*)(id, SEL, void (^)(id)))CodelumiOriginalGetCurrent)(self, _cmd, ^(id result) {
        completion(CodelumiPatchedFetchResult(result));
    });
}

static void CodelumiInstallDescriptorHook(SEL selector, IMP *original, IMP replacement) {
    Class serverClass = objc_lookUpClass("_TtCC9WidgetKit24WidgetExtensionXPCServer14ExportedObject");
    if (serverClass == Nil) { return; }
    Method method = class_getInstanceMethod(serverClass, selector);
    if (method == NULL) { return; }
    *original = method_getImplementation(method);
    method_setImplementation(method, replacement);
}

@interface CodelumiWidgetTransparencyLoader : NSObject
@end

@implementation CodelumiWidgetTransparencyLoader

+ (void)load {
    CodelumiWidgetDiag(@"codelumi.diag.widget.at", [NSDate date]);
    Class descriptorClass = objc_lookUpClass("CHSWidgetDescriptor");
    if (descriptorClass != Nil) {
        NSMutableArray *names = [NSMutableArray array];
        unsigned int count = 0;
        Method *methods = class_copyMethodList(descriptorClass, &count);
        for (unsigned int i = 0; i < count; i++) {
            NSString *name = NSStringFromSelector(method_getName(methods[i]));
            if ([name rangeOfString:@"background"].location != NSNotFound
                || [name rangeOfString:@"transparent"].location != NSNotFound
                || [name rangeOfString:@"vibrant"].location != NSNotFound) {
                [names addObject:name];
            }
        }
        free(methods);
        CodelumiWidgetDiag(@"codelumi.diag.widget.methods",
                           [names sortedArrayUsingSelector:@selector(compare:)]);
    }
    CodelumiInstallDescriptorHook(sel_registerName("getAllCurrentDescriptorsWithCompletion:"),
                                  &CodelumiOriginalGetAll, (IMP)CodelumiGetAll);
    CodelumiInstallDescriptorHook(sel_registerName("getCurrentDescriptorsWithCompletion:"),
                                  &CodelumiOriginalGetCurrent, (IMP)CodelumiGetCurrent);
    BOOL ok = CodelumiOriginalGetAll != NULL || CodelumiOriginalGetCurrent != NULL;
    CodelumiWidgetDiag(@"codelumi.diag.widget.swizzled", ok ? @"ok" : @"noMethod");
}

@end
