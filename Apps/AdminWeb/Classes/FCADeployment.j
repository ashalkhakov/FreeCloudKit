/*
 * FCADeployment.j
 * FreeCloudKitAdmin in a browser
 *
 * Translated from Apps/Admin/FCADeployment.m.
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// What deploying a model to a container came to, or would: the server's
// answer, in words.

@import <Foundation/Foundation.j>

var FCATexts = function(/* id */ said)
{
    var texts = [];

    if ([said isKindOfClass:[CPArray class]])
        for (var i = 0; i < said.length; i++)
            texts.push([said[i] description]);

    return texts;
};

@implementation FCADeployment : CPObject
{
    CPString _container     @accessors(readonly, getter=container);
    int      _version       @accessors(readonly, getter=version);
    BOOL     _madeContainer @accessors(readonly, getter=madeContainer);
    CPArray  _changes       @accessors(readonly, getter=changes);
    CPArray  _keptParts     @accessors(readonly, getter=keptParts);
    BOOL     _tried         @accessors(readonly, getter=tried);
}

- (id)initWithAnswer:(CPDictionary)answer tried:(BOOL)tried
{
    if (self = [super init])
    {
        _tried = tried;
        _container = [[answer objectForKey:@"Container"] description] || @"";
        _version = [answer objectForKey:@"Version"] || 0;
        _madeContainer = !![answer objectForKey:@"Created"];
        _changes = FCATexts([answer objectForKey:@"Changes"]);
        _keptParts = FCATexts([answer objectForKey:@"Kept"]);
    }

    return self;
}

// What it changes, and what it leaves, a line each.
- (CPArray)lines
{
    var lines = _changes.slice();

    for (var i = 0; i < _keptParts.length; i++)
        lines.push([CPString stringWithFormat:@"%@: not in this model, and kept", _keptParts[i]]);

    return lines;
}

- (CPString)summary
{
    var changes = _changes.length === 1 ? @"1 change" : [CPString stringWithFormat:@"%d changes", _changes.length];

    if (_tried)
    {
        if (_madeContainer)
            return [CPString stringWithFormat:@"%@ would be made, with these record types.", _container];

        if (!_changes.length)
            return [CPString stringWithFormat:@"%@ has all of this model already.", _container];

        return [CPString stringWithFormat:@"%@: %@. The app's older versions go on working.", _container, changes];
    }

    if (_madeContainer)
        return [CPString stringWithFormat:@"%@ is made: its app can sync.", _container];

    if (!_changes.length)
        return [CPString stringWithFormat:@"%@ had all of this model already.", _container];

    return [CPString stringWithFormat:@"%@ is at version %d now: %@.", _container, _version, changes];
}

@end
