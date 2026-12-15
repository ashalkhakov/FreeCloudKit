// FreeCloudKit — a place on the Earth as a field's value: CLLocation.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// On Apple's systems this is CoreLocation's. GNUstep has no CoreLocation,
// so there FreeCloudKit has the part of it a record needs: CLLocation as
// a value (coordinates, an altitude, and what a fix says of itself), the
// distance between two, and no more. Nothing here finds where the device
// is.
//
// What the service keeps of a location is its coordinates and its
// altitude (an Edm.GeographyPoint): the rest of a CLLocation (accuracies,
// course, speed, timestamp) stays where it was made.

#pragma once
#import <FreeCloudKit/FCLDefines.h>

#if __has_include(<CoreLocation/CLLocation.h>)
#import <CoreLocation/CoreLocation.h>
#else

NS_ASSUME_NONNULL_BEGIN

typedef double CLLocationDegrees;
typedef double CLLocationDistance;
typedef double CLLocationAccuracy;
typedef double CLLocationSpeed;
typedef double CLLocationDirection;

typedef struct {
  CLLocationDegrees latitude;
  CLLocationDegrees longitude;
} CLLocationCoordinate2D;

FCL_EXPORT const CLLocationCoordinate2D kCLLocationCoordinate2DInvalid;
FCL_EXPORT const CLLocationDistance CLLocationDistanceMax;

static inline CLLocationCoordinate2D CLLocationCoordinate2DMake(CLLocationDegrees latitude, CLLocationDegrees longitude)
{
  CLLocationCoordinate2D coordinate;
  coordinate.latitude = latitude;
  coordinate.longitude = longitude;
  return coordinate;
}

static inline BOOL CLLocationCoordinate2DIsValid(CLLocationCoordinate2D coordinate)
{
  return coordinate.latitude >= -90.0 && coordinate.latitude <= 90.0 && coordinate.longitude >= -180.0 && coordinate.longitude <= 180.0;
}

@interface CLLocation : NSObject <NSCopying, NSSecureCoding>

- (instancetype)initWithLatitude:(CLLocationDegrees)latitude longitude:(CLLocationDegrees)longitude;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate
                          altitude:(CLLocationDistance)altitude
                horizontalAccuracy:(CLLocationAccuracy)horizontalAccuracy
                  verticalAccuracy:(CLLocationAccuracy)verticalAccuracy
                         timestamp:(NSDate *)timestamp;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate
                          altitude:(CLLocationDistance)altitude
                horizontalAccuracy:(CLLocationAccuracy)horizontalAccuracy
                  verticalAccuracy:(CLLocationAccuracy)verticalAccuracy
                            course:(CLLocationDirection)course
                             speed:(CLLocationSpeed)speed
                         timestamp:(NSDate *)timestamp NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder;
- (instancetype)init FCL_UNAVAILABLE;

@property (nonatomic, readonly) CLLocationCoordinate2D coordinate;
// Metres. Its vertical accuracy is negative when the location has none.
@property (nonatomic, readonly) CLLocationDistance altitude;
@property (nonatomic, readonly) CLLocationAccuracy horizontalAccuracy;
@property (nonatomic, readonly) CLLocationAccuracy verticalAccuracy;
@property (nonatomic, readonly) CLLocationDirection course;
@property (nonatomic, readonly) CLLocationSpeed speed;
@property (nonatomic, readonly, copy) NSDate *timestamp;

// Metres along the Earth's surface, taken as a sphere of its mean radius
// (within 0.5% of what CoreLocation measures along the ellipsoid): what
// the service measures too. Altitudes take no part.
- (CLLocationDistance)distanceFromLocation:(const CLLocation *)location;

@end

NS_ASSUME_NONNULL_END

#endif
