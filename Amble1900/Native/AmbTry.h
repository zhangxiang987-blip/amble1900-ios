// 抓 Objective-C 异常：AVAudioFile 读到坏文件时会抛 NSException，Swift 的 do / catch 抓不到，整个 App 会闪退
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 执行 block；没出错返回 nil，抛了异常返回异常说明
NSString *_Nullable amb_try(NS_NOESCAPE void (^block)(void));

NS_ASSUME_NONNULL_END
