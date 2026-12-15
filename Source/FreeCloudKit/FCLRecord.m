// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLInternal.h"

NSString * const FCLRecordZoneDefaultName = @"_defaultZone";
NSString * const FCLCurrentUserDefaultName = @"__defaultOwner__";
NSString * const FCLCoreDataZoneName = @"com.apple.coredata.cloudkit.zone";
NSString * const FCLCoreDataShareZonePrefix = @"com.apple.coredata.cloudkit.share.";

@implementation FCLRecordZoneID

- (instancetype)initWithZoneName:(NSString *)zoneName ownerName:(NSString *)ownerName
{
  self = [super init];
  if (!self) return nil;
  _zoneName = [zoneName copy];
  _ownerName = [ownerName copy];
  return self;
}

+ (BOOL)supportsSecureCoding
{
  return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  NSString *zoneName = [coder decodeObjectOfClass:[NSString class] forKey:@"zoneName"];
  NSString *ownerName = [coder decodeObjectOfClass:[NSString class] forKey:@"ownerName"];
  if (!zoneName) return nil;
  self = [super init];
  if (!self) return nil;
  _zoneName = [zoneName copy];
  _ownerName = [ownerName ?: FCLCurrentUserDefaultName copy];
  return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  [coder encodeObject:_zoneName forKey:@"zoneName"];
  [coder encodeObject:_ownerName forKey:@"ownerName"];
}

- (id)copyWithZone:(NSZone *)zone
{
  return self;
}

- (BOOL)isEqual:(id)other
{
  return [other isKindOfClass:[FCLRecordZoneID class]] && [_zoneName isEqualToString:[other zoneName]] &&
         [_ownerName isEqualToString:[other ownerName]];
}

- (NSUInteger)hash
{
  return _zoneName.hash ^ _ownerName.hash;
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %@:%@>", NSStringFromClass([self class]), _zoneName, _ownerName];
}

@end

@implementation FCLRecordID

@synthesize fcl_recordType = _fcl_recordType;

- (instancetype)initWithRecordName:(NSString *)recordName
{
  return [self initWithRecordName:recordName
                           zoneID:[[FCLRecordZoneID alloc] initWithZoneName:FCLRecordZoneDefaultName ownerName:FCLCurrentUserDefaultName]];
}

- (instancetype)initWithRecordName:(NSString *)recordName zoneID:(FCLRecordZoneID *)zoneID
{
  self = [super init];
  if (!self) return nil;
  _recordName = [recordName copy];
  _zoneID = [zoneID copy];
  return self;
}

+ (BOOL)supportsSecureCoding
{
  return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  NSString *recordName = [coder decodeObjectOfClass:[NSString class] forKey:@"recordName"];
  FCLRecordZoneID *zoneID = [coder decodeObjectOfClass:[FCLRecordZoneID class] forKey:@"zoneID"];
  if (!recordName || !zoneID) return nil;
  self = [super init];
  if (!self) return nil;
  _recordName = [recordName copy];
  _zoneID = zoneID;
  _fcl_recordType = [[coder decodeObjectOfClass:[NSString class] forKey:@"recordType"] copy];
  return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  [coder encodeObject:_recordName forKey:@"recordName"];
  [coder encodeObject:_zoneID forKey:@"zoneID"];
  if (_fcl_recordType) [coder encodeObject:_fcl_recordType forKey:@"recordType"];
}

+ (NSString *)fcl_recordNameNamedBy:(id)value
{
  if ([value isKindOfClass:[FCLReference class]]) return [(FCLReference *)value recordID].recordName;
  if ([value isKindOfClass:[FCLRecordID class]]) return [(FCLRecordID *)value recordName];
  if ([value isKindOfClass:[FCLRecord class]]) return [(FCLRecord *)value recordID].recordName;
  if ([value isKindOfClass:[NSString class]]) return value;
  return nil;
}

- (FCLRecordID *)fcl_IDOfType:(NSString *)recordType
{
  if (recordType ? [recordType isEqualToString:_fcl_recordType] : !_fcl_recordType) return self;
  FCLRecordID *typed = [[FCLRecordID alloc] initWithRecordName:_recordName zoneID:_zoneID];
  typed->_fcl_recordType = [recordType copy];
  return typed;
}

- (id)copyWithZone:(NSZone *)zone
{
  return self;
}

- (BOOL)isEqual:(id)other
{
  return [other isKindOfClass:[FCLRecordID class]] && [_recordName isEqualToString:[other recordName]] && [_zoneID isEqual:[other zoneID]];
}

- (NSUInteger)hash
{
  return _recordName.hash ^ _zoneID.hash;
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %@ in %@>", NSStringFromClass([self class]), _recordName, _zoneID];
}

@end

// What a field may hold, archived.
static NSSet<Class> *FCLFieldClasses(void)
{
  return [NSSet setWithObjects:[NSDictionary class], [NSArray class], [NSString class], [NSNumber class], [NSDate class], [NSData class],
                               [FCLReference class], [FCLRecordID class], [FCLAsset class], [CLLocation class], nil];
}

@implementation FCLRecord {
  NSMutableDictionary<NSString *, id> *_values;
  NSMutableSet<NSString *> *_changed;
  NSString *_etag;
  // Who made it and who changed it last, as the service names them.
  NSString *_creator;
  NSString *_modifier;
  BOOL _parentIsToBeSaved;
}

- (instancetype)initWithRecordType:(NSString *)recordType
{
  return [self initWithRecordType:recordType recordID:[[FCLRecordID alloc] initWithRecordName:[NSUUID UUID].UUIDString]];
}

- (instancetype)initWithRecordType:(NSString *)recordType zoneID:(FCLRecordZoneID *)zoneID
{
  return [self initWithRecordType:recordType recordID:[[FCLRecordID alloc] initWithRecordName:[NSUUID UUID].UUIDString zoneID:zoneID]];
}

- (instancetype)initWithRecordType:(NSString *)recordType recordID:(FCLRecordID *)recordID
{
  self = [super init];
  if (!self) return nil;
  _recordType = [recordType copy];
  // Its own ID knows the type, which a database then need not look for;
  // the caller's is left as it was made.
  _recordID = [recordID fcl_IDOfType:recordType];
  _values = [NSMutableDictionary dictionary];
  _changed = [NSMutableSet set];
  return self;
}

+ (BOOL)supportsSecureCoding
{
  return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  NSString *recordType = [coder decodeObjectOfClass:[NSString class] forKey:@"recordType"];
  FCLRecordID *recordID = [coder decodeObjectOfClass:[FCLRecordID class] forKey:@"recordID"];
  if (!recordType || !recordID) return nil;
  self = [super init];
  if (!self) return nil;
  _recordType = [recordType copy];
  _recordID = [recordID fcl_IDOfType:recordType];
  _recordChangeTag = [[coder decodeObjectOfClass:[NSString class] forKey:@"changeTag"] copy];
  _etag = [[coder decodeObjectOfClass:[NSString class] forKey:@"etag"] copy];
  _modificationDate = [[coder decodeObjectOfClass:[NSDate class] forKey:@"modified"] copy];
  _creationDate = [[coder decodeObjectOfClass:[NSDate class] forKey:@"created"] copy];
  _creator = [[coder decodeObjectOfClass:[NSString class] forKey:@"creator"] copy];
  _modifier = [[coder decodeObjectOfClass:[NSString class] forKey:@"modifier"] copy];
  _parent = [[coder decodeObjectOfClass:[FCLReference class] forKey:@"parent"] copy];
  _share = [[coder decodeObjectOfClass:[FCLReference class] forKey:@"share"] copy];
  _parentIsToBeSaved = [coder decodeBoolForKey:@"parentChanged"];
  NSDictionary *values = [coder decodeObjectOfClasses:FCLFieldClasses() forKey:@"values"];
  NSArray *changed = [coder decodeObjectOfClasses:[NSSet setWithObjects:[NSArray class], [NSString class], nil] forKey:@"changed"];
  _values = [NSMutableDictionary dictionaryWithDictionary:[values isKindOfClass:[NSDictionary class]] ? values : @{}];
  _changed = [NSMutableSet setWithArray:[changed isKindOfClass:[NSArray class]] ? changed : @[]];
  return self;
}

- (void)encodeSystemFieldsWithCoder:(NSCoder *)coder
{
  [coder encodeObject:_recordType forKey:@"recordType"];
  [coder encodeObject:_recordID forKey:@"recordID"];
  if (_recordChangeTag) [coder encodeObject:_recordChangeTag forKey:@"changeTag"];
  if (_etag) [coder encodeObject:_etag forKey:@"etag"];
  if (_modificationDate) [coder encodeObject:_modificationDate forKey:@"modified"];
  if (_creationDate) [coder encodeObject:_creationDate forKey:@"created"];
  if (_creator) [coder encodeObject:_creator forKey:@"creator"];
  if (_modifier) [coder encodeObject:_modifier forKey:@"modifier"];
  if (_parent) [coder encodeObject:_parent forKey:@"parent"];
  if (_share) [coder encodeObject:_share forKey:@"share"];
  if (_parentIsToBeSaved) [coder encodeBool:YES forKey:@"parentChanged"];
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  [self encodeSystemFieldsWithCoder:coder];
  [coder encodeObject:[_values copy] forKey:@"values"];
  [coder encodeObject:_changed.allObjects forKey:@"changed"];
}

- (id)copyWithZone:(NSZone *)zone
{
  FCLRecord *copy = [[FCLRecord alloc] initWithRecordType:_recordType recordID:_recordID];
  [copy->_values setDictionary:_values];
  [copy->_changed setSet:_changed];
  copy->_recordChangeTag = [_recordChangeTag copy];
  copy->_etag = [_etag copy];
  copy->_modificationDate = [_modificationDate copy];
  copy->_creationDate = [_creationDate copy];
  copy->_creator = [_creator copy];
  copy->_modifier = [_modifier copy];
  copy->_parent = _parent;
  copy->_share = _share;
  copy->_parentIsToBeSaved = _parentIsToBeSaved;
  return copy;
}

- (id<FCLRecordKeyValueSetting>)encryptedValues
{
  return self;
}

- (FCLRecordID *)creatorUserRecordID
{
  return _creator ? [[FCLRecordID alloc] initWithRecordName:_creator] : nil;
}

- (FCLRecordID *)lastModifiedUserRecordID
{
  return _modifier ? [[FCLRecordID alloc] initWithRecordName:_modifier] : nil;
}

#pragma mark The record it is under

- (void)setParent:(FCLReference *)parent
{
  if (parent == _parent || [parent isEqual:_parent]) return;
  _parent = [parent copy];
  _parentIsToBeSaved = YES;
}

- (void)setParentReferenceFromRecord:(FCLRecord *)parentRecord
{
  [self setParentReferenceFromRecordID:parentRecord.recordID];
}

- (void)setParentReferenceFromRecordID:(FCLRecordID *)parentRecordID
{
  self.parent = parentRecordID ? [[FCLReference alloc] initWithRecordID:parentRecordID action:FCLReferenceActionNone] : nil;
}

#pragma mark What a container and a database know of it

- (NSString *)fcl_rowName
{
  return _recordID.recordName;
}

- (void)fcl_takeParent:(FCLReference *)parent share:(FCLReference *)share
{
  _parent = [parent copy];
  _share = [share copy];
  _parentIsToBeSaved = NO;
}

- (BOOL)fcl_parentIsToBeSaved
{
  return _parentIsToBeSaved;
}

- (void)fcl_parentIsOfType:(NSString *)recordType
{
  if (_parent) _parent = [[FCLReference alloc] initWithRecordID:[_parent.recordID fcl_IDOfType:recordType] action:_parent.referenceAction];
}

- (void)fcl_isSharedBy:(FCLShare *)share
{
  _share = [[FCLReference alloc] initWithRecord:share action:FCLReferenceActionNone];
}

- (void)fcl_setRecordChangeTag:(NSString *)tag
{
  _recordChangeTag = [tag copy];
}

- (NSString *)fcl_ETag
{
  return _etag;
}

- (void)fcl_takeValue:(id)value forKey:(NSString *)key
{
  if (value) _values[key] = value;
  else [_values removeObjectForKey:key];
}

// The names of the records a field's value may refer to: one (text may be
// a name, as Core Data keeps a to-one at CloudKit), or those a list's
// references name (text in a list is text).
static NSArray<NSString *> *FCLNamesReferredToBy(id value)
{
  if (![value isKindOfClass:[NSArray class]]) {
    NSString *name = [FCLRecordID fcl_recordNameNamedBy:value];
    return name ? @[ name ] : @[];
  }
  NSMutableArray<NSString *> *names = [NSMutableArray array];
  for (id each in value) {
    NSString *name = [each isKindOfClass:[NSString class]] ? nil : [FCLRecordID fcl_recordNameNamedBy:each];
    if (name) [names addObject:name];
  }
  return names;
}

static unsigned long long FCLSizeOf(id value)
{
  if ([value isKindOfClass:[NSData class]]) return [value length];
  if ([value isKindOfClass:[NSString class]]) return [value lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
  if ([value isKindOfClass:[FCLAsset class]]) {
    NSString *path = [value fileURL].path;
    return path ? [[[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL] fileSize] : 0;
  }
  unsigned long long size = 16;
  if ([value isKindOfClass:[NSArray class]]) for (id each in value) size += FCLSizeOf(each);
  return size;
}

- (unsigned long long)fcl_size
{
  unsigned long long size = 256;
  for (NSString *key in [self allKeys]) size += key.length + FCLSizeOf(self[key]);
  return size;
}

- (NSSet<NSString *> *)fcl_namesReferredTo
{
  NSMutableSet<NSString *> *names = [NSMutableSet set];
  for (NSString *key in [self allKeys]) [names addObjectsFromArray:FCLNamesReferredToBy(self[key])];
  if (_parent) [names addObject:_parent.recordID.recordName];
  return names;
}

- (NSSet<NSString *> *)fcl_fieldsReferringToAnyNamed:(NSSet<NSString *> *)names
{
  NSMutableSet<NSString *> *fields = [NSMutableSet set];
  for (NSString *key in [self allKeys]) {
    for (NSString *name in FCLNamesReferredToBy(self[key])) if ([names containsObject:name]) [fields addObject:key];
  }
  return fields;
}

- (void)fcl_isAtService:(NSString *)etag modified:(NSDate *)modified created:(NSDate *)created creator:(NSString *)creator
               modifier:(NSString *)modifier
{
  _etag = [etag copy];
  _recordChangeTag = [etag copy];
  if (modified) _modificationDate = [modified copy];
  if (created) _creationDate = [created copy];
  if (creator) _creator = [creator copy];
  if (modifier) _modifier = [modifier copy];
  [_changed removeAllObjects];
}

- (void)fcl_isAtServiceAs:(FCLRecord *)other
{
  [self fcl_isAtService:other->_etag modified:other->_modificationDate created:other->_creationDate creator:other->_creator modifier:other->_modifier];
  [self fcl_takeParent:other->_parent share:other->_share];
}

#pragma mark Fields

- (id)objectForKey:(NSString *)key
{
  return _values[key];
}

- (void)setObject:(id)object forKey:(NSString *)key
{
  if (object) _values[key] = object;
  else [_values removeObjectForKey:key];
  [_changed addObject:key];
}

- (NSArray<NSString *> *)allKeys
{
  return [_values.allKeys sortedArrayUsingSelector:@selector(compare:)];
}

- (NSArray<NSString *> *)changedKeys
{
  return [_changed.allObjects sortedArrayUsingSelector:@selector(compare:)];
}

- (id)objectForKeyedSubscript:(NSString *)key
{
  return [self objectForKey:key];
}

- (void)setObject:(id)object forKeyedSubscript:(NSString *)key
{
  [self setObject:object forKey:key];
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %@ %@ %@>", NSStringFromClass([self class]), _recordType, _recordID.recordName, _values];
}

@end

@implementation FCLReference

- (instancetype)initWithRecordID:(FCLRecordID *)recordID action:(FCLReferenceAction)action
{
  self = [super init];
  if (!self) return nil;
  _recordID = [recordID copy];
  _referenceAction = action;
  return self;
}

- (instancetype)initWithRecord:(FCLRecord *)record action:(FCLReferenceAction)action
{
  return [self initWithRecordID:record.recordID action:action];
}

+ (BOOL)supportsSecureCoding
{
  return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  FCLRecordID *recordID = [coder decodeObjectOfClass:[FCLRecordID class] forKey:@"recordID"];
  if (!recordID) return nil;
  self = [super init];
  if (!self) return nil;
  _recordID = recordID;
  _referenceAction = (FCLReferenceAction)[coder decodeIntegerForKey:@"action"];
  return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  [coder encodeObject:_recordID forKey:@"recordID"];
  [coder encodeInteger:(NSInteger)_referenceAction forKey:@"action"];
}

- (id)copyWithZone:(NSZone *)zone
{
  return self;
}

- (BOOL)isEqual:(id)other
{
  return [other isKindOfClass:[FCLReference class]] && [_recordID isEqual:[other recordID]];
}

- (NSUInteger)hash
{
  return _recordID.hash;
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %@>", NSStringFromClass([self class]), _recordID.recordName];
}

@end

#pragma mark -

@implementation FCLAsset {
  // The file is the library's own, made of what the service sent: it
  // goes when the asset does.
  BOOL _ownsFile;
}

- (instancetype)initWithFileURL:(NSURL *)fileURL
{
  self = [super init];
  if (!self) return nil;
  _fileURL = [fileURL copy];
  return self;
}

+ (BOOL)supportsSecureCoding
{
  return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  self = [super init];
  if (!self) return nil;
  // (As text: gnustep-base's NSURL does not archive securely.)
  NSString *address = [coder decodeObjectOfClass:[NSString class] forKey:@"fileURL"];
  _fileURL = address.length ? [NSURL URLWithString:address] : nil;
  return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  if (_fileURL) [coder encodeObject:_fileURL.absoluteString forKey:@"fileURL"];
}

- (void)dealloc
{
  if (_ownsFile && _fileURL) [[NSFileManager defaultManager] removeItemAtURL:_fileURL error:NULL];
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %@>", NSStringFromClass([self class]), _fileURL.path];
}

+ (FCLAsset *)fcl_assetOfData:(NSData *)data
{
  NSURL *folder = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:@"FreeCloudKit-assets" isDirectory:YES];
  if (![[NSFileManager defaultManager] createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:NULL]) return nil;
  NSURL *file = [folder URLByAppendingPathComponent:[NSUUID UUID].UUIDString];
  if (![data writeToURL:file atomically:NO]) return nil;
  FCLAsset *asset = [[FCLAsset alloc] initWithFileURL:file];
  asset->_ownsFile = YES;
  return asset;
}

- (NSData *)fcl_data:(NSError **)error
{
  NSData *data = _fileURL.isFileURL ? [NSData dataWithContentsOfURL:_fileURL options:NSDataReadingMappedIfSafe error:NULL] : nil;
  if (!data && error) {
    *error = [NSError fcl_errorWithCode:FCLErrorAssetFileNotFound
                                message:[NSString stringWithFormat:@"The asset's file %@ cannot be read.", _fileURL.path ?: @"(none)"]];
  }
  return data;
}

@end
