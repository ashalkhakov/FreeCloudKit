/*
 * FCLSchema.j
 * FreeCloudKitAdmin in a browser
 *
 * Translated from Source/FreeCloudKit/FCLSchema.m.
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// What a container's databases keep, said as data: an app's model, less
// all that is the app's own (FCLSchema.h says what, and shows one).
//
// Only what says a model as a schema is here, and what reads one back: the
// page sends it to the server, which says what is wrong with it and what
// deploying it changes. JSON is JavaScript's own.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

@import "FCAServerCall.j"

var FCLSchemaFormatKey = @"freeCloudKitSchema",
    FCLSchemaEntitiesKey = @"entities",
    FCLSchemaFormat = 1,
    FCLCompositeAttributeType = 2100;

// The types attributes have, as a schema names them.
var FCLSchemaTypes = function()
{
    return { "string": CPStringAttributeType, "int16": CPInteger16AttributeType, "int32": CPInteger32AttributeType,
             "int64": CPInteger64AttributeType, "decimal": CPDecimalAttributeType, "double": CPDoubleAttributeType,
             "float": CPFloatAttributeType, "boolean": CPBooleanAttributeType, "date": CPDateAttributeType,
             "binary": CPBinaryDataAttributeType, "uuid": CPUUIDAttributeType, "uri": CPURIAttributeType,
             // A list or a place (its userInfo's OData.type says of what),
             // and an attribute of several elements.
             "transformable": CPTransformableAttributeType, "composite": FCLCompositeAttributeType };
};

var FCLSchemaTypeOf = function(/* CPAttributeDescription */ attribute)
{
    var types = FCLSchemaTypes();

    for (var name in types)
        if (types[name] === [attribute attributeType])
            return name;

    return String([attribute attributeType]);
};

// A default, as JSON has it; nil: none, or of a kind that has none here.
var FCLSchemaDefault = function(value, type)
{
    if (value === nil || value === undefined)
        return nil;

    switch (type)
    {
        case CPStringAttributeType:
            return [value isKindOfClass:[CPString class]] ? value : nil;

        case CPDecimalAttributeType:
            return [value description];

        case CPBooleanAttributeType:
            return [value boolValue] ? true : false;

        case CPInteger16AttributeType:
        case CPInteger32AttributeType:
        case CPInteger64AttributeType:
            return Math.trunc([value doubleValue]);

        case CPDoubleAttributeType:
        case CPFloatAttributeType:
            return [value doubleValue];

        case CPDateAttributeType:
            return [value isKindOfClass:[CPDate class]] ? [value timeIntervalSinceReferenceDate] : nil;

        case CPUUIDAttributeType:
            return [value isKindOfClass:[CPUUID class]] ? [value UUIDString] : nil;

        case CPURIAttributeType:
            return [value isKindOfClass:[CPURL class]] ? [value absoluteString] : nil;

        case CPBinaryDataAttributeType:
            return [value isKindOfClass:[CPData class]] ? [value base64] : nil;

        default:
            return nil;
    }
};

// A value as JSON has it; undefined for one it has none of.
var FCLJSONOf = function(value)
{
    if (value === nil || value === undefined)
        return undefined;

    if (typeof value === "string" || typeof value === "boolean")
        return value;

    if (typeof value === "number")
        return isFinite(value) ? value : undefined;

    if (value === [CPNull null])
        return null;

    if ([value isKindOfClass:[CPArray class]])
    {
        var array = value.map(FCLJSONOf);

        return array.indexOf(undefined) >= 0 ? undefined : array;
    }

    if ([value isKindOfClass:[CPDictionary class]])
    {
        var said = {},
            keys = [value allKeys];

        for (var i = 0; i < keys.length; i++)
            if ((said[keys[i]] = FCLJSONOf([value objectForKey:keys[i]])) === undefined)
                return undefined;

        return said;
    }

    return undefined;
};

// What of a userInfo JSON can say; nil: nothing.
var FCLSchemaUserInfo = function(/* CPDictionary */ userInfo)
{
    var kept = {},
        keys = [userInfo allKeys] || [];

    for (var i = 0; i < keys.length; i++)
    {
        var said = FCLJSONOf([userInfo objectForKey:keys[i]]);

        if (said !== undefined)
            kept[keys[i]] = said;
    }

    return Object.keys(kept).length ? kept : nil;
};

var FCLSchemaOfAttribute = function(/* CPAttributeDescription */ attribute)
{
    var said = { "type": FCLSchemaTypeOf(attribute) },
        otherwise = FCLSchemaDefault([attribute defaultValue], [attribute attributeType]),
        userInfo = FCLSchemaUserInfo([attribute userInfo]);

    if (otherwise !== nil)
        said["default"] = otherwise;

    if (otherwise !== nil && ![attribute isOptional])
        said["required"] = true;

    if ([attribute allowsExternalBinaryDataStorage])
        said["external"] = true;

    if (userInfo)
        said["userInfo"] = userInfo;

    if ([attribute isKindOfClass:[CPCompositeAttributeDescription class]])
    {
        var elements = [attribute elements];

        said["elements"] = {};

        for (var i = 0; i < elements.length; i++)
            said["elements"][[elements[i] name]] = FCLSchemaOfAttribute(elements[i]);
    }

    return said;
};

var FCLSchemaOfRelationship = function(/* CPRelationshipDescription */ relationship)
{
    var said = { "to": [[relationship destinationEntity] name] || @"" },
        userInfo = FCLSchemaUserInfo([relationship userInfo]);

    if ([relationship inverseRelationship])
        said["inverse"] = [[relationship inverseRelationship] name];

    if ([relationship isToMany])
        said["many"] = true;

    if ([relationship isOrdered])
        said["ordered"] = true;

    if ([relationship deleteRule] === CPCascadeDeleteRule)
        said["delete"] = @"cascade";

    if ([relationship deleteRule] === CPNoActionDeleteRule)
        said["delete"] = @"none";

    if (userInfo)
        said["userInfo"] = userInfo;

    return said;
};

var FCLSchemaOfEntity = function(/* CPEntityDescription */ entity)
{
    var said = { "attributes": {}, "relationships": {} },
        properties = [entity properties],
        userInfo = FCLSchemaUserInfo([entity userInfo]);

    for (var i = 0; i < properties.length; i++)
    {
        var property = properties[i];

        // (Apple's lists what is inherited too.)
        if ([property isTransient] || [[[entity superentity] propertiesByName] objectForKey:[property name]])
            continue;

        if ([property isKindOfClass:[CPAttributeDescription class]])
            said["attributes"][[property name]] = FCLSchemaOfAttribute(property);

        if ([property isKindOfClass:[CPRelationshipDescription class]])
            said["relationships"][[property name]] = FCLSchemaOfRelationship(property);
    }

    if ([entity isAbstract])
        said["abstract"] = true;

    if ([entity superentity])
        said["superentity"] = [[entity superentity] name];

    if (userInfo)
        said["userInfo"] = userInfo;

    return said;
};

// Which way an entity's rows go, as its userInfo, or that of one it
// derives from, says (ODataSync.direction); nil: it does not. (FCLModel.m)
var FCLDirectionOf = function(/* CPEntityDescription */ entity)
{
    for (var each = entity; each; each = [each superentity])
    {
        var direction = [[each userInfo] objectForKey:@"ODataSync.direction"];

        if (direction != nil)
            return String(direction).toLowerCase();
    }

    return nil;
};

@implementation FCLSchema : CPObject
{
    // As its JSON has them.
    JSObject _entities;
}

- (id)initWithEntities:(JSObject)entities
{
    if (self = [super init])
        _entities = entities;

    return self;
}

// The schema of an app's model as the app has it. configurations: those
// whose stores are mirrored, as a model with a configuration that stays on
// the device has it; nil: every entity.
+ (FCLSchema)schemaOfModel:(CPManagedObjectModel)model configurations:(CPArray)configurations
{
    var waiting = [];

    if (configurations)
        for (var i = 0; i < configurations.length; i++)
            waiting = waiting.concat([model entitiesForConfiguration:configurations[i]] || []);
    else
        waiting = [model entities].slice();

    waiting = waiting.filter(function(entity)
    {
        // One that says it stays on the device.
        var direction = FCLDirectionOf(entity);

        return !direction || [@"down", @"up", @"both"].indexOf(direction) >= 0;
    });

    // With what they derive from and lead to: a model has all of it or is none.
    var entities = {};

    while (waiting.length)
    {
        var entity = waiting.pop(),
            name = [entity name];

        if (!name || entities[name])
            continue;

        entities[name] = FCLSchemaOfEntity(entity);

        if ([entity superentity])
            waiting.push([entity superentity]);

        var relationships = [[entity relationshipsByName] allValues];

        for (var i = 0; i < relationships.length; i++)
            if ([relationships[i] destinationEntity] && ![relationships[i] isTransient])
                waiting.push([relationships[i] destinationEntity]);
    }

    return [[self alloc] initWithEntities:entities];
}

// The schema a text says. nil, with the error, when it says none. (Whether
// each entity can be read is the server's to say.)
+ (FCLSchema)schemaWithText:(CPString)text error:(@ref)error
{
    var said = nil,
        problem = nil;

    try
    {
        said = JSON.parse(text);
    }
    catch (exception)
    {
    }

    if (said === nil || typeof said !== "object" || typeof said[FCLSchemaFormatKey] !== "number")
        problem = @"This is no FreeCloudKit schema.";
    else if (said[FCLSchemaFormatKey] !== FCLSchemaFormat)
        problem = @"The schema is of another version of FreeCloudKit than this one.";
    else if (said[FCLSchemaEntitiesKey] === nil || typeof said[FCLSchemaEntitiesKey] !== "object" || Array.isArray(said[FCLSchemaEntitiesKey]))
        problem = @"The schema has no entities.";

    if (problem)
    {
        if (error)
            @deref(error) = [FCAServerCall errorSaying:problem];

        return nil;
    }

    return [[self alloc] initWithEntities:said[FCLSchemaEntitiesKey]];
}

- (JSObject)said
{
    var said = {};

    said[FCLSchemaFormatKey] = FCLSchemaFormat;
    said[FCLSchemaEntitiesKey] = _entities;

    return said;
}

// As JSON (FCLSchema's data).
- (CPString)JSON
{
    return JSON.stringify([self said]);
}

// And for a person to read, and a version control system to compare: its
// keys in order.
- (CPString)text
{
    return JSON.stringify([self said], function(key, value)
    {
        if (value === null || typeof value !== "object" || Array.isArray(value))
            return value;

        var sorted = {};

        Object.keys(value).sort().forEach(function(each)
        {
            sorted[each] = value[each];
        });

        return sorted;
    }, 2);
}

- (CPArray)recordTypes
{
    return Object.keys(_entities).sort();
}

@end
