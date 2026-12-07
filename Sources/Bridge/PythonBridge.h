#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PythonRunControl : NSObject
- (void)cancel;
@end

@interface PythonExecutionOutput : NSObject
@property (nonatomic, copy, readonly) NSString *stdoutText;
@property (nonatomic, copy, readonly) NSString *stderrText;
@property (nonatomic, readonly) NSInteger exitCode;
- (instancetype)initWithStdout:(NSString *)outText stderrText:(NSString *)errText exitCode:(NSInteger)code;
@end

@interface PythonBridge : NSObject
+ (NSString *)pythonVersionString;
+ (nullable NSString *)startupErrorForResources:(NSString *)resources
                                           site:(NSString *)site NS_SWIFT_NAME(startupError(resources:site:));
+ (PythonExecutionOutput *)executeMode:(NSString *)mode
                               payload:(NSString *)payload
                                   cwd:(NSString *)cwd
                                  argv:(NSArray<NSString *> *)argv
                                   env:(NSDictionary<NSString *, NSString *> *)env
                                 input:(NSString *)input
                               control:(PythonRunControl *)control
    NS_SWIFT_NAME(execute(mode:payload:cwd:argv:env:input:control:));
@end

NS_ASSUME_NONNULL_END
