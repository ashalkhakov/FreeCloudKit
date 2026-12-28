/*
 * FCAAdminModel.j
 * FreeCloudKitAdmin in a browser
 *
 * Translated from Apps/Admin/FCAAdminModel.m.
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The model of the server's admin API (docs/server.md): its containers and
// its tenants.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

// said: what its userInfo says of it (OData.key, OData.computed), if
// anything.
var FCAAttribute = function(/* CPString */ name, /* CPAttributeType */ type, /* CPString */ said)
{
    var attribute = [[CPAttributeDescription alloc] init];

    [attribute setName:name];
    [attribute setAttributeType:type];
    [attribute setOptional:said !== @"OData.key"];

    if (said)
        [attribute setUserInfo:[CPDictionary dictionaryWithObject:@"YES" forKey:said]];

    return attribute;
};

var FCAEntity = function(/* CPString */ className, /* CPString */ name, /* CPString */ set, /* CPArray */ attributes)
{
    var entity = [[CPEntityDescription alloc] init];

    [entity setName:name];
    [entity setManagedObjectClassName:className];
    [entity setUserInfo:[CPDictionary dictionaryWithObject:set forKey:@"OData.entitySet"]];
    [entity setProperties:attributes];

    return entity;
};

@implementation CPManagedObjectModel (FCAAdmin)

+ (CPManagedObjectModel)fca_adminModel
{
    var key = @"OData.key",
        computed = @"OData.computed",
        model = [[CPManagedObjectModel alloc] init];

    [model setEntities:[
        FCAEntity(@"FCAContainer", @"Container", @"Containers", [
            FCAAttribute(@"identifier", CPStringAttributeType, key),
            FCAAttribute(@"displayName", CPStringAttributeType, nil),
            FCAAttribute(@"owner", CPStringAttributeType, nil),
            FCAAttribute(@"shareURL", CPStringAttributeType, nil),
            FCAAttribute(@"enabled", CPBooleanAttributeType, nil),
            FCAAttribute(@"created", CPDateAttributeType, computed),
            FCAAttribute(@"version", CPInteger32AttributeType, computed),
            FCAAttribute(@"deployed", CPDateAttributeType, computed),
            FCAAttribute(@"deployedBy", CPStringAttributeType, computed),
            FCAAttribute(@"recordTypes", CPStringAttributeType, computed)
        ]),
        FCAEntity(@"FCATenant", @"Tenant", @"Tenants", [
            FCAAttribute(@"name", CPStringAttributeType, key),
            FCAAttribute(@"displayName", CPStringAttributeType, nil),
            FCAAttribute(@"group", CPStringAttributeType, nil),
            FCAAttribute(@"storeKind", CPStringAttributeType, nil),
            FCAAttribute(@"storeLocation", CPStringAttributeType, nil),
            FCAAttribute(@"storeSchema", CPStringAttributeType, nil),
            FCAAttribute(@"enabled", CPBooleanAttributeType, nil),
            FCAAttribute(@"created", CPDateAttributeType, computed)
        ])
    ]];

    return model;
}

@end
