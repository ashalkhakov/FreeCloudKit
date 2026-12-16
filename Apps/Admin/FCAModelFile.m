// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCAModelFile.h"
#import <FreeCloudKit/FCLSchema.h>

@implementation FCAModelFile {
  // One of them: a compiled model, or a schema as it is.
  NSManagedObjectModel *_model;
  FCLSchema *_schema;
}

+ (NSArray<NSString *> *)extensions
{
  return @[ @"momd", @"mom", @"app", @"json" ];
}

+ (instancetype)fileAtURL:(NSURL *)url error:(NSError **)error
{
  FCAModelFile *file = [[self alloc] init];
  file->_name = [url.lastPathComponent copy];
  file->_configurations = @[];
  if ([url.pathExtension.lowercaseString isEqualToString:@"json"]) {
    file->_schema = [FCLSchema schemaWithContentsOfURL:url configurations:nil error:error];
    return file->_schema ? file : nil;
  }
  file->_model = [FCLSchema modelAtURL:url error:error];
  if (!file->_model) return nil;
  // (Core Data's name for all of it, on either system.)
  NSMutableArray<NSString *> *named = [file->_model.configurations mutableCopy];
  [named removeObject:@"PF_DEFAULT_CONFIGURATION_NAME"];
  [named removeObject:@""];
  file->_configurations = [named sortedArrayUsingSelector:@selector(compare:)];
  return file;
}

- (FCLSchema *)schemaOfConfiguration:(NSString *)configuration
{
  return _schema ?: [FCLSchema schemaOfModel:_model configurations:configuration ? @[ configuration ] : nil];
}

@end
