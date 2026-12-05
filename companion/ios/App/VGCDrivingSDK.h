#import <Foundation/Foundation.h>
#import <CoreLocation/CoreLocation.h>
NS_ASSUME_NONNULL_BEGIN
@interface VGCDrivingSDK : NSObject
@property(nonatomic, readonly) BOOL available;
@property(nonatomic, copy, nullable) void (^onPlaces)(NSArray<NSDictionary *> *);
@property(nonatomic, copy, nullable) void (^onRoute)(NSArray<NSDictionary *> *, NSInteger);
@property(nonatomic, copy, nullable) void (^onGuidance)(NSDictionary *);
@property(nonatomic, copy, nullable) void (^onState)(NSString *);
- (BOOL)enableWithKey:(NSString *)key NS_SWIFT_NAME(enable(key:));
- (BOOL)searchFor:(NSString *)query NS_SWIFT_NAME(search(query:));
- (BOOL)planToLatitude:(double)latitude longitude:(double)longitude NS_SWIFT_NAME(plan(latitude:longitude:));
- (BOOL)beginSimulation:(BOOL)simulated NS_SWIFT_NAME(begin(simulated:));
- (CLLocationCoordinate2D)alignStreetCoordinate:(CLLocationCoordinate2D)coordinate NS_SWIFT_NAME(alignStreet(_:));
- (void)setEmulatorPaused:(BOOL)paused NS_SWIFT_NAME(setEmulatorPaused(_:));
- (void)stop;
- (void)disable;
@end
NS_ASSUME_NONNULL_END
