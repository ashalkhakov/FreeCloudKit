// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLTenantMove.h"

// How many rows are read and saved at a time.
static const NSUInteger FCLTenantMoveBatch = 500;

static NSError *FCLTenantMoveError(NSString *message)
{
  return [NSError errorWithDomain:NSCocoaErrorDomain code:NSPersistentStoreSaveError userInfo:@{ NSLocalizedDescriptionKey: message }];
}

@implementation FCLTenantMove {
  FCLServerStore *_source;
  FCLServerStore *_destination;
  NSManagedObjectContext *_from;
  NSManagedObjectContext *_to;
  // A row of the source to the row it became.
  NSMutableDictionary<NSManagedObjectID *, NSManagedObjectID *> *_copies;
}

- (instancetype)initWithSource:(FCLServerStore *)source destination:(FCLServerStore *)destination
{
  self = [super init];
  if (!self) return nil;
  _source = source;
  _destination = destination;
  _copies = [NSMutableDictionary dictionary];
  return self;
}

// The entities whose rows are their own: every one that is not abstract.
- (NSArray<NSEntityDescription *> *)entities
{
  NSMutableArray *entities = [NSMutableArray array];
  for (NSEntityDescription *entity in _from.persistentStoreCoordinator.managedObjectModel.entities) {
    if (!entity.isAbstract) [entities addObject:entity];
  }
  return entities;
}

// The rows of an entity itself (not of those that derive from it), in a
// context, by their IDs.
- (NSArray<NSManagedObjectID *> *)rowsOf:(NSEntityDescription *)entity in:(NSManagedObjectContext *)context error:(NSError **)error
{
  NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:entity.name];
  request.includesSubentities = NO;
  request.resultType = NSManagedObjectIDResultType;
  return [context executeFetchRequest:request error:error];
}

- (BOOL)destinationIsEmpty:(NSError **)error
{
  for (NSEntityDescription *entity in [self entities]) {
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:entity.name];
    request.includesSubentities = NO;
    request.fetchLimit = 1;
    NSArray *found = [_to executeFetchRequest:request error:error];
    if (!found) return NO;
    if (found.count) {
      if (error) {
        *error = FCLTenantMoveError([NSString stringWithFormat:@"%@ holds data already (%@): a tenant is moved to storage that is empty",
                                                               _destination.place, entity.name]);
      }
      return NO;
    }
  }
  return YES;
}

// Each batch of an entity's rows handed to the block, and saved after it;
// both contexts emptied between batches.
- (BOOL)eachBatchOf:(NSEntityDescription *)entity do:(void (^)(NSArray<NSManagedObjectID *> *rows))block error:(NSError **)error
{
  NSArray<NSManagedObjectID *> *rows = [self rowsOf:entity in:_from error:error];
  if (!rows) return NO;
  for (NSUInteger start = 0; start < rows.count; start += FCLTenantMoveBatch) {
    @autoreleasepool {
      block([rows subarrayWithRange:NSMakeRange(start, MIN(FCLTenantMoveBatch, rows.count - start))]);
      NSError *failure = nil;
      BOOL saved = NO;
      // What a store raises, an error like any other.
      @try {
        saved = [_to save:&failure];
      } @catch (NSException *exception) {
        failure = FCLTenantMoveError(exception.reason ?: exception.name);
      }
      if (!saved) {
        if (error) {
          *error = FCLTenantMoveError([NSString stringWithFormat:@"the rows of %@ were not saved in %@: %@", entity.name, _destination.place,
                                                                 failure.localizedDescription]);
        }
        return NO;
      }
      [_from reset];
      [_to reset];
    }
  }
  return YES;
}

// The rows, with their attributes.
- (BOOL)copyRowsOf:(NSEntityDescription *)entity error:(NSError **)error
{
  return [self eachBatchOf:entity do:^(NSArray<NSManagedObjectID *> *rows) {
    NSMutableArray<NSManagedObject *> *made = [NSMutableArray array];
    for (NSManagedObjectID *row in rows) {
      NSManagedObject *source = [self->_from objectWithID:row];
      NSManagedObject *copy = [NSEntityDescription insertNewObjectForEntityForName:entity.name inManagedObjectContext:self->_to];
      for (NSAttributeDescription *attribute in entity.attributesByName.allValues) {
        if (attribute.isTransient) continue;
        [copy setValue:[source valueForKey:attribute.name] forKey:attribute.name];
      }
      [made addObject:copy];
    }
    [self->_to obtainPermanentIDsForObjects:made error:NULL];
    for (NSUInteger i = 0; i < rows.count; i++) self->_copies[rows[i]] = made[i].objectID;
    self->_countOfRows += rows.count;
  } error:error];
}

- (NSManagedObject *)copyOf:(NSManagedObject *)source
{
  NSManagedObjectID *copy = source ? _copies[source.objectID] : nil;
  return copy ? [_to objectWithID:copy] : nil;
}

// What refers to what, once every row is there: each to-one, and a to-many
// that no to-one of the other side carries.
- (BOOL)copyRelationshipsOf:(NSEntityDescription *)entity error:(NSError **)error
{
  NSMutableArray<NSRelationshipDescription *> *carried = [NSMutableArray array];
  for (NSRelationshipDescription *relationship in entity.relationshipsByName.allValues) {
    if (relationship.isTransient) continue;
    if (!relationship.isToMany || !relationship.inverseRelationship || relationship.inverseRelationship.isToMany) [carried addObject:relationship];
  }
  if (!carried.count) return YES;
  return [self eachBatchOf:entity do:^(NSArray<NSManagedObjectID *> *rows) {
    for (NSManagedObjectID *row in rows) {
      NSManagedObject *source = [self->_from objectWithID:row];
      NSManagedObject *copy = [self copyOf:source];
      for (NSRelationshipDescription *relationship in carried) {
        id related = [source valueForKey:relationship.name];
        if (!relationship.isToMany) {
          NSManagedObject *other = [self copyOf:related];
          if (other) [copy setValue:other forKey:relationship.name];
          continue;
        }
        id others = relationship.isOrdered ? [NSMutableOrderedSet orderedSet] : [NSMutableSet set];
        for (NSManagedObject *each in related) {
          NSManagedObject *other = [self copyOf:each];
          if (other) [others addObject:other];
        }
        if ([others count]) [copy setValue:others forKey:relationship.name];
      }
    }
  } error:error];
}

- (BOOL)run:(NSError **)error
{
  NSPersistentStoreCoordinator *from = [_source open:error];
  if (!from) return NO;
  NSPersistentStoreCoordinator *to = [_destination open:error];
  if (!to) return NO;
  _from = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
  _from.persistentStoreCoordinator = from;
  _from.undoManager = nil;
  _to = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
  _to.persistentStoreCoordinator = to;
  _to.undoManager = nil;
  __block BOOL done = NO;
  __block NSError *failure = nil;
  [_to performBlockAndWait:^{
    [self->_from performBlockAndWait:^{
      NSError *why = nil;
      done = [self destinationIsEmpty:&why];
      for (NSEntityDescription *entity in done ? [self entities] : @[]) {
        if (!(done = [self copyRowsOf:entity error:&why])) break;
      }
      for (NSEntityDescription *entity in done ? [self entities] : @[]) {
        if (!(done = [self copyRelationshipsOf:entity error:&why])) break;
      }
      failure = why;
    }];
  }];
  _from = nil;
  _to = nil;
  [_copies removeAllObjects];
  if (!done && error) *error = failure;
  return done;
}

@end
