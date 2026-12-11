#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface IosSystemResult : NSObject
@property (nonatomic, copy) NSData *standardOutput;
@property (nonatomic, copy) NSData *standardError;
@property (nonatomic) int32_t status;
@property (nonatomic) BOOL available;
@property (nonatomic, copy) NSString *failureReason;
@end

/// Chạy một lệnh qua ios_system trong tiến trình app (native).
/// Trả về available=NO nếu bản build không nhúng ios_system.
@interface IosSystemBridge : NSObject
+ (BOOL)isAvailable;
+ (NSArray<NSString *> *)commandNames;
+ (IosSystemResult *)runCommand:(NSString *)command
                         inputData:(nullable NSData *)inputData
                    workspacePath:(NSString *)workspacePath
                 workingDirectory:(nullable NSString *)workingDirectory
                    environment:(NSDictionary<NSString *, NSString *> *)environment;
@end

NS_ASSUME_NONNULL_END
