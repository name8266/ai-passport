#import "VGCDrivingSDK.h"
#import <QuartzCore/QuartzCore.h>
#if __has_include(<AMapNaviKit/AMapNaviKit.h>) && __has_include(<AMapFoundationKit/AMapFoundationKit.h>) && __has_include(<AMapSearchKit/AMapSearchKit.h>)
#import <AMapNaviKit/AMapNaviKit.h>
#import <AMapFoundationKit/AMapFoundationKit.h>
#import <AMapSearchKit/AMapSearchKit.h>
#if __has_include(<MAMapKit/MAMapKit.h>)
#import <MAMapKit/MAMapKit.h>
#define VG_SEPARATE_MAP 1
#endif
#define VG_AMAP 1
#endif

#if VG_AMAP
@interface VGCDrivingSDK () <AMapNaviDriveManagerDelegate, AMapNaviDriveDataRepresentable, AMapSearchDelegate>
@property(nonatomic, strong) AMapNaviDriveManager *manager;
@property(nonatomic, strong) AMapSearchAPI *places;
@property(nonatomic, nullable, strong) AMapInputTipsSearchRequest *searchRequest;
@property(nonatomic, copy) NSString *lastRouteKey;
@property(nonatomic) BOOL navigating;
@property(nonatomic) BOOL awaitingRoute;
@property(nonatomic) BOOL weakGPS;
@property(nonatomic, copy, nullable) NSDictionary *lastPose;
@property(nonatomic) CFTimeInterval lastPoseAt;
@end
#endif

@implementation VGCDrivingSDK
-(BOOL)available {
#if VG_AMAP
    return YES;
#else
    return NO;
#endif
}

- (BOOL)enableWithKey:(NSString *)key {
#if VG_AMAP
    if (key.length == 0) return NO;
    if (self.manager && self.places) return YES;
    // Called only after the phone user has accepted the separately presented SDK notice.
    [[AMapNaviManagerConfig sharedConfig] updatePrivacyShow:AMapPrivacyShowStatusDidShow privacyInfo:AMapPrivacyInfoStatusDidContain];
    [[AMapNaviManagerConfig sharedConfig] updatePrivacyAgree:AMapPrivacyAgreeStatusDidAgree];
    [AMapSearchAPI updatePrivacyShow:AMapPrivacyShowStatusDidShow privacyInfo:AMapPrivacyInfoStatusDidContain];
    [AMapSearchAPI updatePrivacyAgree:AMapPrivacyAgreeStatusDidAgree];
#if VG_SEPARATE_MAP
    [MAMapView updatePrivacyShow:AMapPrivacyShowStatusDidShow privacyInfo:AMapPrivacyInfoStatusDidContain];
    [MAMapView updatePrivacyAgree:AMapPrivacyAgreeStatusDidAgree];
#endif
    [AMapServices sharedServices].enableHTTPS = YES;
    [AMapServices sharedServices].apiKey = key;
    self.manager = [AMapNaviDriveManager sharedInstance];
    self.manager.delegate = self;
    [self.manager addDataRepresentative:self];
    self.places = [AMapSearchAPI new];
    self.places.delegate = self;
    self.lastRouteKey = @"";
    return self.manager && self.places;
#else
    (void)key; return NO;
#endif
}

- (BOOL)searchFor:(NSString *)query {
#if VG_AMAP
    if (!self.places || !query.length) return NO;
    AMapInputTipsSearchRequest *request = [AMapInputTipsSearchRequest new];
    request.keywords = query;
    self.searchRequest = request;
    [self.places AMapInputTipsSearch:request];
    return YES;
#else
    (void)query; return NO;
#endif
}

- (BOOL)planToLatitude:(double)latitude longitude:(double)longitude {
#if VG_AMAP
    if (!self.manager || self.navigating || self.awaitingRoute) return NO;
    AMapNaviPoint *end = [AMapNaviPoint locationWithLatitude:latitude longitude:longitude];
    if (!end) return NO;
    self.lastRouteKey = @"";
    self.awaitingRoute = YES;
    BOOL ok = [self.manager calculateDriveRouteWithEndPoints:@[end] wayPoints:nil drivingStrategy:AMapNaviDrivingStrategySingleDefault];
    if (!ok) self.awaitingRoute = NO;
    return ok;
#else
    (void)latitude; (void)longitude; return NO;
#endif
}

- (BOOL)beginSimulation:(BOOL)simulated {
#if VG_AMAP
    if (!self.manager.naviRoute || self.navigating) return NO;
    self.navigating = YES;
    self.weakGPS = NO;
    self.lastPose = nil;
    self.lastPoseAt = 0;
    self.manager.allowsBackgroundLocationUpdates = !simulated;
    self.manager.pausesLocationUpdatesAutomatically = simulated;
    BOOL ok = simulated ? [self.manager startEmulatorNavi] : [self.manager startGPSNavi];
    if (!ok) { self.navigating = NO; self.manager.allowsBackgroundLocationUpdates = NO; }
    return ok;
#else
    (void)simulated; return NO;
#endif
}

- (CLLocationCoordinate2D)alignStreetCoordinate:(CLLocationCoordinate2D)coordinate {
#if VG_AMAP
    return AMapCoordinateConvert(coordinate, AMapCoordinateTypeGPS);
#else
    return coordinate;
#endif
}
- (void)stop {
#if VG_AMAP
    self.awaitingRoute = NO;
    self.navigating = NO;
    [self.manager stopNavi];
    self.manager.allowsBackgroundLocationUpdates = NO;
    self.manager.pausesLocationUpdatesAutomatically = YES;
    self.lastRouteKey = @"";
#endif
}

- (void)disable {
#if VG_AMAP
    [self stop];
    self.searchRequest = nil;
    self.places.delegate = nil;
    self.places = nil;
    self.manager.delegate = nil;
    [self.manager removeDataRepresentative:self];
    self.manager = nil;
    [AMapNaviDriveManager destroyInstance];
#endif
}

#if VG_AMAP
- (void)emitState:(NSString *)value {
    if ([NSThread isMainThread]) { if(self.onState) self.onState(value); }
    else dispatch_async(dispatch_get_main_queue(), ^{ if(self.onState) self.onState(value); });
}
- (void)onInputTipsSearchDone:(AMapInputTipsSearchRequest *)request response:(AMapInputTipsSearchResponse *)response {
    if (request != self.searchRequest) return;
    NSMutableArray *result = [NSMutableArray array];
    for (AMapTip *tip in response.tips) {
        if (!tip.uid.length || !tip.location || !tip.name.length) continue;
        [result addObject:@{@"name": tip.name, @"address": tip.address ?: @"",
                            @"lat": @(tip.location.latitude), @"lon": @(tip.location.longitude)}];
        if (result.count >= 6) break;
    }
    NSArray *values = [result copy];
    dispatch_async(dispatch_get_main_queue(), ^{ if(request == self.searchRequest && self.onPlaces) self.onPlaces(values); });
}
- (void)AMapSearchRequest:(id)request didFailWithError:(NSError *)error {
    if (request == self.searchRequest) [self emitState:[NSString stringWithFormat:@"searchError:%ld", (long)error.code]];
}
- (void)emitRoute:(AMapNaviDriveManager *)manager {
    AMapNaviRoute *route = manager.naviRoute;
    if (!route) return;
    NSString *key = [NSString stringWithFormat:@"%ld:%lu:%ld", (long)manager.naviRouteID, (unsigned long)route.routeUID, (long)route.routeLength];
    if ([self.lastRouteKey isEqualToString:key]) return;
    self.lastRouteKey = key;
    NSMutableArray *points = [NSMutableArray array];
    if (route.routeCoordinates.count <= 15000) for (AMapNaviPoint *p in route.routeCoordinates)
        [points addObject:@{@"lat":@(p.latitude),@"lon":@(p.longitude)}];
    NSArray *result = [points copy];
    const NSInteger meters = route.routeLength;
    dispatch_async(dispatch_get_main_queue(), ^{ if(self.onRoute) self.onRoute(result, meters); });
}
- (void)driveManager:(AMapNaviDriveManager *)m onCalculateRouteSuccessWithType:(AMapNaviRoutePlanType)type {
    if (self.awaitingRoute || self.navigating) [self emitRoute:m];
    self.awaitingRoute = NO;
    // The SDK can succeed without replacing geometry, for example after a short deviation.
    if (self.navigating && (NSInteger)type == 2 && m.naviRoute) [self emitState:@"rerouteReady"];
}
- (void)driveManager:(AMapNaviDriveManager *)m onCalculateRouteFailure:(NSError *)error routePlanType:(AMapNaviRoutePlanType)type {
    (void)m; (void)type; self.awaitingRoute = NO; [self emitState:[NSString stringWithFormat:@"routeError:%ld", (long)error.code]];
}
- (void)driveManager:(AMapNaviDriveManager *)m error:(NSError *)error {
    (void)m; [self emitState:[NSString stringWithFormat:@"sdkError:%ld", (long)error.code]];
}
- (void)driveManagerNeedRecalculateRouteForYaw:(AMapNaviDriveManager *)m {
    (void)m; if(self.navigating) [self emitState:@"rerouting"];
}
- (void)driveManager:(AMapNaviDriveManager *)m updateGPSSignalStrength:(AMapNaviGPSSignalStrength)strength {
    (void)m;
    self.weakGPS = (NSInteger)strength == 2;
    if (self.navigating && self.weakGPS) [self emitState:@"weakGPS"];
}
- (void)driveManagerOnArrivedDestination:(AMapNaviDriveManager *)m { (void)m; if(self.navigating) { self.navigating = NO; [self emitState:@"arrival"]; } }
- (void)driveManagerDidEndEmulatorNavi:(AMapNaviDriveManager *)m { (void)m; if(self.navigating) { self.navigating = NO; [self emitState:@"simulationEnd"]; } }
- (void)driveManager:(AMapNaviDriveManager *)m updateNaviLocation:(AMapNaviLocation *)position {
    (void)m;
    if (!self.navigating || !position.coordinate) return;
    self.lastPose = @{@"lat":@(position.coordinate.latitude), @"lon":@(position.coordinate.longitude),
                      @"speed":@(position.speed), @"heading":@(position.heading)};
    self.lastPoseAt = CACurrentMediaTime();
}
- (void)driveManager:(AMapNaviDriveManager *)m updateNaviInfo:(AMapNaviInfo *)info {
    if(!info || !self.navigating || self.weakGPS) return;
    NSDictionary *pose = self.lastPose;
    if (!pose || CACurrentMediaTime() - self.lastPoseAt >= 3.5) {
        [self emitState:@"staleGPS"]; return;
    }
    [self emitRoute:m];
    NSMutableDictionary *frame = [@{@"icon":@(info.iconType), @"next":@(info.segmentRemainDistance),
        @"remaining":@(info.routeRemainDistance), @"road":info.nextRoadName ?: @"", @"currentRoad":info.currentRoadName ?: @""} mutableCopy];
    [frame addEntriesFromDictionary:pose];
    NSDictionary *value = [frame copy];
    dispatch_async(dispatch_get_main_queue(), ^{ if(self.navigating && self.onGuidance) self.onGuidance(value); });
}
#endif
@end
