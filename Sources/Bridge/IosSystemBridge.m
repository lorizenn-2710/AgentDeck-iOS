#import "IosSystemBridge.h"

#if __has_include(<ios_system/ios_system.h>)
#import <ios_system/ios_system.h>
#define AGENTDECK_HAS_IOS_SYSTEM 1
#else
#define AGENTDECK_HAS_IOS_SYSTEM 0
#endif

@implementation IosSystemResult
- (instancetype)init {
    if ((self = [super init])) {
        _standardOutput = [NSData data];
        _standardError = [NSData data];
        _status = 0;
        _available = NO;
        _failureReason = @"";
    }
    return self;
}
@end

#if AGENTDECK_HAS_IOS_SYSTEM

static dispatch_queue_t AgentDeckNativeQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("com.astrix.agentdeck.ios-system", DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

static NSData *ReadFileHandle(FILE *file) {
    if (file == NULL) { return [NSData data]; }
    fflush(file);
    long length = ftell(file);
    if (length < 0) { return [NSData data]; }
    rewind(file);
    NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger) length];
    size_t read = fread(data.mutableBytes, 1, (size_t) length, file);
    if (read < (size_t) length) { data.length = read; }
    return data;
}

static NSString *RewriteWorkspace(NSString *command, NSString *workspace) {
    if (workspace.length == 0) { return command; }
    return [command stringByReplacingOccurrencesOfString:@"/Workspace" withString:workspace];
}

@implementation IosSystemBridge

+ (BOOL)isAvailable {
    return YES;
}

+ (NSArray<NSString *> *)commandNames {
    static NSArray<NSString *> *cached;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        initializeEnvironment();
        NSSet<NSString *> *embedded = [NSSet setWithArray:@[
            @"SELF", @"ios_system.framework", @"files.framework", @"shell.framework",
            @"tar.framework", @"text.framework", @"awk.framework", @"curl_ios.framework"
        ]];
        NSMutableSet<NSString *> *names = [NSMutableSet set];
        for (NSString *resource in @[@"commandDictionary", @"extraCommandsDictionary"]) {
            NSURL *url = [NSBundle.mainBundle URLForResource:resource withExtension:@"plist"];
            if (url == nil) { continue; }
            NSDictionary *dictionary = [NSDictionary dictionaryWithContentsOfURL:url];
            for (NSString *key in dictionary) {
                NSArray *entry = dictionary[key];
                if (![entry isKindOfClass:[NSArray class]] || entry.count == 0) { continue; }
                NSString *framework = [entry[0] isKindOfClass:[NSString class]] ? entry[0] : @"";
                if ([embedded containsObject:framework]) { [names addObject:key]; }
            }
        }
        cached = names.allObjects;
    });
    return cached;
}

+ (IosSystemResult *)runCommand:(NSString *)command
                          inputData:(NSData *)inputData
                  workspacePath:(NSString *)workspacePath
               workingDirectory:(NSString *)workingDirectory
                    environment:(NSDictionary<NSString *, NSString *> *)environment {
    __block IosSystemResult *result = [IosSystemResult new];
    dispatch_sync(AgentDeckNativeQueue(), ^{
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            initializeEnvironment();
            if (workspacePath.length > 0) {
                ios_setMiniRoot(workspacePath);
            }
        });
        if (workspacePath.length > 0) {
            ios_setMiniRoot(workspacePath);
        }
        for (NSString *key in environment) {
            ios_setenv(key.UTF8String, environment[key].UTF8String, 1);
        }

        FILE *input = tmpfile();
        FILE *output = tmpfile();
        FILE *errors = tmpfile();
        if (input == NULL || output == NULL || errors == NULL) {
            if (input) fclose(input);
            if (output) fclose(output);
            if (errors) fclose(errors);
            result.available = NO;
            result.failureReason = @"Không tạo được tệp tạm cho ios_system.";
            result.status = 1;
            return;
        }
        if (inputData.length > 0) {
            fwrite(inputData.bytes, 1, inputData.length, input);
        }
        rewind(input);

        FILE *savedIn = thread_stdin, *savedOut = thread_stdout, *savedErr = thread_stderr;
        thread_stdin = input;
        thread_stdout = output;
        thread_stderr = errors;

        NSString *directory = workingDirectory.length > 0 ? workingDirectory : workspacePath;
        if (directory.length > 0) {
            NSString *quoted = [directory stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"];
            NSString *changeDirectory = [NSString stringWithFormat:@"cd '%@'", quoted];
            ios_system(changeDirectory.UTF8String);
        }
        NSString *rewritten = RewriteWorkspace(command, workspacePath);
        int status = ios_system(rewritten.UTF8String);

        fflush(output);
        fflush(errors);
        result.standardOutput = ReadFileHandle(output);
        result.standardError = ReadFileHandle(errors);
        result.status = (int32_t) status;
        result.available = YES;
        result.failureReason = @"";

        thread_stdin = savedIn;
        thread_stdout = savedOut;
        thread_stderr = savedErr;
        fclose(input);
        fclose(output);
        fclose(errors);
    });
    return result;
}

@end

#else

@implementation IosSystemBridge
+ (BOOL)isAvailable { return NO; }
+ (NSArray<NSString *> *)commandNames { return @[]; }
+ (IosSystemResult *)runCommand:(NSString *)command
                          inputData:(NSData *)inputData
                  workspacePath:(NSString *)workspacePath
               workingDirectory:(NSString *)workingDirectory
                    environment:(NSDictionary<NSString *, NSString *> *)environment {
    IosSystemResult *result = [IosSystemResult new];
    result.available = NO;
    result.status = 127;
    result.failureReason = @"Bản build này không nhúng ios_system. Chạy scripts/fetch_ios_system.sh rồi build lại.";
    return result;
}
@end

#endif
