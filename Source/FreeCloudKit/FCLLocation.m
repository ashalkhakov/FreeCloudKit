// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLInternal.h"
#import <ODataKit/ODataGeographyPoint.h>

#if !__has_include(<CoreLocation/CLLocation.h>)

const CLLocationCoordinate2D kCLLocationCoordinate2DInvalid = { -180.0, -180.0 };
const CLLocationDistance CLLocationDistanceMax = 1.7976931348623157e308;

@implementation CLLocation

- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate
                          altitude:(CLLocationDistance)altitude
                horizontalAccuracy:(CLLocationAccuracy)horizontalAccuracy
                  verticalAccuracy:(CLLocationAccuracy)verticalAccuracy
                            course:(CLLocationDirection)course
                             speed:(CLLocationSpeed)speed
                         timestamp:(NSDate *)timestamp
{
  self = [super init];
  if (!self) return nil;
  _coordinate = coordinate;
  _altitude = altitude;
  _horizontalAccuracy = horizontalAccuracy;
  _verticalAccuracy = verticalAccuracy;
  _course = course;
  _speed = speed;
  _timestamp = [timestamp copy] ?: [NSDate date];
  return self;
}

- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate
                          altitude:(CLLocationDistance)altitude
                horizontalAccuracy:(CLLocationAccuracy)horizontalAccuracy
                  verticalAccuracy:(CLLocationAccuracy)verticalAccuracy
                         timestamp:(NSDate *)timestamp
{
  return [self initWithCoordinate:coordinate altitude:altitude horizontalAccuracy:horizontalAccuracy verticalAccuracy:verticalAccuracy
                           course:-1.0 speed:-1.0 timestamp:timestamp];
}

// As CoreLocation makes one of coordinates alone: exact, and at no
// height that is known.
- (instancetype)initWithLatitude:(CLLocationDegrees)latitude longitude:(CLLocationDegrees)longitude
{
  return [self initWithCoordinate:CLLocationCoordinate2DMake(latitude, longitude) altitude:0.0 horizontalAccuracy:0.0 verticalAccuracy:-1.0
                        timestamp:[NSDate date]];
}

+ (BOOL)supportsSecureCoding
{
  return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  NSDate *timestamp = [coder decodeObjectOfClass:[NSDate class] forKey:@"timestamp"];
  return [self initWithCoordinate:CLLocationCoordinate2DMake([coder decodeDoubleForKey:@"latitude"], [coder decodeDoubleForKey:@"longitude"])
                         altitude:[coder decodeDoubleForKey:@"altitude"]
               horizontalAccuracy:[coder decodeDoubleForKey:@"horizontalAccuracy"]
                 verticalAccuracy:[coder decodeDoubleForKey:@"verticalAccuracy"]
                           course:[coder decodeDoubleForKey:@"course"]
                            speed:[coder decodeDoubleForKey:@"speed"]
                        timestamp:timestamp ?: [NSDate date]];
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  [coder encodeDouble:_coordinate.latitude forKey:@"latitude"];
  [coder encodeDouble:_coordinate.longitude forKey:@"longitude"];
  [coder encodeDouble:_altitude forKey:@"altitude"];
  [coder encodeDouble:_horizontalAccuracy forKey:@"horizontalAccuracy"];
  [coder encodeDouble:_verticalAccuracy forKey:@"verticalAccuracy"];
  [coder encodeDouble:_course forKey:@"course"];
  [coder encodeDouble:_speed forKey:@"speed"];
  [coder encodeObject:_timestamp forKey:@"timestamp"];
}

- (id)copyWithZone:(NSZone *)zone
{
  return self;
}

- (CLLocationDistance)distanceFromLocation:(const CLLocation *)location
{
  return [[self fcl_point] distanceToPoint:[(CLLocation *)location fcl_point]];
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%+.8f,%+.8f> +/- %.2fm (speed %.2f mps / course %.2f) @ %@", _coordinate.latitude, _coordinate.longitude,
                                    _horizontalAccuracy, _speed, _course, _timestamp];
}

@end

#endif

@implementation CLLocation (FCLPoints)

- (ODataGeographyPoint *)fcl_point
{
  CLLocationCoordinate2D coordinate = self.coordinate;
  // A height it does not know is none.
  return [ODataGeographyPoint pointWithLatitude:coordinate.latitude longitude:coordinate.longitude
                                       altitude:self.verticalAccuracy >= 0.0 ? @(self.altitude) : nil];
}

+ (CLLocation *)fcl_locationOfPoint:(ODataGeographyPoint *)point
{
  CLLocationCoordinate2D coordinate = CLLocationCoordinate2DMake(point.latitude, point.longitude);
  // Nothing says when, or how exactly: none is claimed.
  return [[CLLocation alloc] initWithCoordinate:coordinate altitude:point.altitude.doubleValue horizontalAccuracy:0.0
                               verticalAccuracy:point.altitude ? 0.0 : -1.0 timestamp:[NSDate dateWithTimeIntervalSince1970:0]];
}

- (BOOL)fcl_isPlace
{
  return CLLocationCoordinate2DIsValid(self.coordinate);
}

@end
