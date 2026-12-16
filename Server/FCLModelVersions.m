// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLModelVersions.h"
#import <ODataSync/ODataSync.h>

static NSError *FCLNoModelError(NSString *message)
{
  return [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:@{ NSLocalizedDescriptionKey: message }];
}

@interface FCLModelVersions ()
- (instancetype)initWithName:(NSString *)name;
@end

#pragma mark A compiled model's

@interface FCLCompiledModelVersions : FCLModelVersions
@end

@implementation FCLCompiledModelVersions {
  NSURL *_URL;
  NSArray<NSURL *> *_files;
}

- (instancetype)initWithURL:(NSURL *)url
{
  self = [super initWithName:url.lastPathComponent];
  if (!self) return nil;
  _URL = url;
  // Each version's compiled file: a .momd's, or the .mom itself.
  NSFileManager *files = [NSFileManager defaultManager];
  BOOL directory = NO;
  NSMutableArray *found = [NSMutableArray array];
  if ([files fileExistsAtPath:url.path isDirectory:&directory] && !directory) [found addObject:url];
  for (NSString *name in directory ? [[files contentsOfDirectoryAtPath:url.path error:NULL] sortedArrayUsingSelector:@selector(compare:)] : @[]) {
    if ([name.pathExtension isEqualToString:@"mom"]) [found addObject:[url URLByAppendingPathComponent:name]];
  }
  _files = found;
  return self;
}

- (NSManagedObjectModel *)currentModel:(NSError **)error
{
  NSManagedObjectModel *model = ODataSyncModelAtURL(_URL, NULL);
  if (model.entities.count) return model;
  if (error) *error = FCLNoModelError([NSString stringWithFormat:@"%@ is not a compiled model (.momd, .mom)", _URL.path]);
  return nil;
}

- (NSUInteger)count
{
  return _files.count;
}

- (NSManagedObjectModel *)modelOfVersion:(NSUInteger)index
{
  return ODataSyncModelAtURL(_files[index], NULL);
}

@end

#pragma mark Schemas'

@interface FCLSchemaVersions : FCLModelVersions
@end

@implementation FCLSchemaVersions {
  NSArray<FCLSchema *> *_schemas;
}

- (instancetype)initWithSchemas:(NSArray<FCLSchema *> *)schemas name:(NSString *)name
{
  self = [super initWithName:name];
  if (self) _schemas = [schemas copy];
  return self;
}

- (NSManagedObjectModel *)currentModel:(NSError **)error
{
  NSManagedObjectModel *model = [_schemas.firstObject model];
  if (!model && error) *error = FCLNoModelError([NSString stringWithFormat:@"no schema is deployed to %@", self.name]);
  return model;
}

- (NSUInteger)count
{
  return _schemas.count;
}

- (NSManagedObjectModel *)modelOfVersion:(NSUInteger)index
{
  return [_schemas[index] model];
}

@end

#pragma mark Either

@implementation FCLModelVersions

- (instancetype)initWithName:(NSString *)name
{
  self = [super init];
  if (self) _name = [name copy];
  return self;
}

+ (instancetype)versionsOfCompiledModelAtURL:(NSURL *)url
{
  return [[FCLCompiledModelVersions alloc] initWithURL:url];
}

+ (instancetype)versionsOfSchemas:(NSArray<FCLSchema *> *)schemas named:(NSString *)name
{
  return [[FCLSchemaVersions alloc] initWithSchemas:schemas name:name];
}

- (NSManagedObjectModel *)currentModel:(NSError **)error
{
  [self doesNotRecognizeSelector:_cmd];
  return nil;
}

- (NSUInteger)count
{
  return 0;
}

- (NSManagedObjectModel *)modelOfVersion:(NSUInteger)index
{
  return nil;
}

@end
