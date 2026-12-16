/*
 * FCAModelFile.j
 * FreeCloudKitAdmin in a browser
 *
 * Translated from Apps/Admin/FCAModelFile.m.
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The file a user chose to deploy: a compiled model, whose configurations
// they may choose of, or a schema saved as JSON.
//
// A browser gives a page the bytes of single files, so the model is the
// .mom (one version of a .momd, which is a folder of them).

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

@import "FCABinaryPropertyList.j"
@import "FCAServerCall.j"
@import "FCLSchema.j"

// The bytes' characters, as UTF-8 has them.
var FCATextOf = function(/* Uint8Array */ bytes)
{
    return new TextDecoder("utf-8").decode(bytes);
};

@implementation FCAModelFile : CPObject
{
    CPString             _name           @accessors(readonly, getter=name);
    CPArray              _configurations @accessors(readonly, getter=configurations);
    // One of them: a compiled model, or a schema as it is.
    CPManagedObjectModel _model;
    FCLSchema            _schema;
}

+ (CPArray)extensions
{
    return [@"mom", @"json"];
}

// The file of that name with those bytes; nil, with the error, when there
// is no model in it.
+ (FCAModelFile)fileNamed:(CPString)name bytes:(Uint8Array)bytes error:(@ref)error
{
    var file = [[self alloc] init];

    file._name = name;
    file._configurations = [];

    if (name.toLowerCase().endsWith(@".json"))
    {
        file._schema = [FCLSchema schemaWithText:FCATextOf(bytes) error:error];

        return file._schema ? file : nil;
    }

    file._model = [self modelIn:bytes];

    if (![[file._model entities] count])
    {
        if (error)
            @deref(error) = [FCAServerCall errorSaying:[CPString stringWithFormat:@"%@ is no compiled model (.mom).", name]];

        return nil;
    }

    // (Core Data's name for all of it, on either system.)
    file._configurations = ([file._model configurations] || []).filter(function(each)
    {
        return each && each !== @"PF_DEFAULT_CONFIGURATION_NAME";
    }).sort();

    return file;
}

+ (CPManagedObjectModel)modelIn:(Uint8Array)bytes
{
    var list = [FCABinaryPropertyList objectIn:bytes],
        data = list != nil ? [CPData dataWithPlistObject:list] : [CPData dataWithRawString:FCATextOf(bytes)],
        model = nil;

    try
    {
        model = [CDModelUnarchiver objectWithData:data];
    }
    catch (exception)
    {
    }

    return [model isKindOfClass:[CPManagedObjectModel class]] ? model : nil;
}

// What is deployed of it: of one configuration, or (nil) of all.
- (FCLSchema)schemaOfConfiguration:(CPString)configuration
{
    return _schema || [FCLSchema schemaOfModel:_model configurations:configuration ? [configuration] : nil];
}

@end
