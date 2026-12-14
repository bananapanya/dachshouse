#import "Bridge.h"
#import <objc/runtime.h>

// PowerUI is optional. Check the entire interface before calling even the initializer.
@protocol DSCharging
- (instancetype)initWithClientName:(NSString *)name;
- (BOOL)isMCLSupported;
- (NSArray<NSNumber *> *)availableChargeLimitsWithError:(NSError **)error;
- (uint8_t)getMCLLimitWithError:(NSError **)error;
- (BOOL)setMCLLimit:(uint8_t)limit error:(NSError **)error;
@end

static id<DSCharging> client(void) {
#if defined(__arm64__)
    if (@available(macOS 26.4, *)) {
        static Class cls;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            if (![[NSBundle bundleWithPath:@"/System/Library/PrivateFrameworks/PowerUI.framework"] load]) return;
            Class candidate = NSClassFromString(@"PowerUISmartChargeClient");
            if (!candidate) return;
            unsigned count = 0;
            struct objc_method_description *methods = protocol_copyMethodDescriptionList(@protocol(DSCharging), YES, YES, &count);
            BOOL matches = count > 0;
            for (unsigned i = 0; i < count; i++) {
                Method method = class_getInstanceMethod(candidate, methods[i].name);
                if (!method || strcmp(method_getTypeEncoding(method), methods[i].types)) matches = NO;
            }
            free(methods);
            if (matches) cls = candidate;
        });
        id<DSCharging> c = [(id<DSCharging>)[cls alloc] initWithClientName:@"DachsHouse"];
        return [c isMCLSupported] ? c : nil;
    }
#endif
    return nil;
}

NSArray<NSNumber *> *DSChargeOptions(void) {
    @try {
        NSError *error = nil;
        NSArray *options = [client() availableChargeLimitsWithError:&error];
        if (error || ![options isKindOfClass:[NSArray class]]) return nil;
        for (id option in options) {
            if (![option isKindOfClass:[NSNumber class]]) return nil;
        }
        return options;
    } @catch (NSException *exception) { return nil; }
}

NSInteger DSCurrentChargeLimit(void) {
    @try {
        NSError *error = nil;
        uint8_t limit = [client() getMCLLimitWithError:&error];
        return error ? 0 : limit;
    } @catch (NSException *exception) { return 0; }
}

BOOL DSSetChargeLimit(NSInteger percent) {
    @try {
        if (percent < 80 || percent > 100 || percent % 5 != 0) return NO;
        id<DSCharging> c = client();
        NSError *error = nil;
        if (![[c availableChargeLimitsWithError:&error] containsObject:@(percent)] || error) return NO;
        return [c setMCLLimit:(uint8_t)percent error:&error] && !error;
    } @catch (NSException *exception) { return NO; }
}
