/*
 * FCABinaryPropertyList.j
 * FreeCloudKitAdmin in a browser
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// A binary property list ("bplist00") read into Cappuccino's objects.
//
// A compiled model is a keyed archive in one, and Cappuccino's own reader
// knows the XML form alone, which is what FreeCoreData for Cappuccino has
// its models in. A keyed archive's references come out as the XML form has
// them: a dictionary of one key, CF$UID.
//
// The format is Apple's, as CoreFoundation's CFBinaryPList.c documents it:
// objects, a table of where each is, and a trailer that says how long an
// offset and a reference are.

@import <Foundation/Foundation.j>

@implementation FCABinaryPropertyList : CPObject
{
    Uint8Array _bytes;
    CPArray    _offsets;
    int        _referenceSize;
    // Deeper than any model's, so that a list that holds itself ends.
    int        _depth;
}

// Whether the bytes are one, by their first eight.
+ (BOOL)isIn:(Uint8Array)bytes
{
    return bytes.length > 40 && String.fromCharCode.apply(null, bytes.subarray(0, 8)) === @"bplist00";
}

// The object the bytes hold; nil: they hold none that can be read.
+ (id)objectIn:(Uint8Array)bytes
{
    if (![self isIn:bytes])
        return nil;

    try
    {
        return [[[self alloc] initWithBytes:bytes] root];
    }
    catch (exception)
    {
        return nil;
    }
}

- (id)initWithBytes:(Uint8Array)bytes
{
    if (self = [super init])
        _bytes = bytes;

    return self;
}

- (int)numberAt:(int)place length:(int)length
{
    if (place < 0 || place + length > _bytes.length)
        throw new Error("out of the property list");

    var number = 0;

    for (var i = 0; i < length; i++)
        number = number * 256 + _bytes[place + i];

    return number;
}

- (id)root
{
    var trailer = _bytes.length - 32,
        offsetSize = _bytes[trailer + 6],
        count = [self numberAt:trailer + 8 length:8],
        top = [self numberAt:trailer + 16 length:8],
        table = [self numberAt:trailer + 24 length:8];

    _referenceSize = _bytes[trailer + 7];
    _offsets = [];
    _depth = 0;

    if (count > _bytes.length)
        throw new Error("more objects than bytes");

    for (var i = 0; i < count; i++)
        _offsets.push([self numberAt:table + i * offsetSize length:offsetSize]);

    return [self object:top];
}

- (id)object:(int)reference
{
    if (reference >= _offsets.length || ++_depth > 200)
        throw new Error("no such object");

    var object = [self objectAt:_offsets[reference]];

    _depth--;

    return object;
}

- (id)objectAt:(int)place
{
    var marker = [self numberAt:place length:1],
        kind = marker >> 4,
        size = marker & 15,
        start = place + 1;

    if (kind === 0)
        return size === 8 ? NO : size === 9 ? YES : [CPNull null];

    // Integers of 8 bytes are signed; those that are longer are none of a
    // model's.
    if (kind === 1)
    {
        var length = 1 << size,
            number = [self numberAt:start length:length];

        return length === 8 && _bytes[start] >= 128 ? number - Math.pow(2, 64) : number;
    }

    if (kind === 2 || kind === 3)
    {
        var view = new DataView(_bytes.buffer, _bytes.byteOffset + start, 1 << size),
            real = size === 2 ? view.getFloat32(0) : view.getFloat64(0);

        return kind === 2 ? real : [CPDate dateWithTimeIntervalSinceReferenceDate:real];
    }

    if (kind === 8)
        return [CPDictionary dictionaryWithObject:[self numberAt:start length:size + 1] forKey:@"CF$UID"];

    // The rest have a length, of its own when it is 15 or more.
    if (size === 15)
    {
        var digits = 1 << (_bytes[start] & 15);

        size = [self numberAt:start + 1 length:digits];
        start += 1 + digits;
    }

    if (kind === 4)
        return [CPData dataWithBase64:btoa([self charactersAt:start count:size width:1])];

    if (kind === 5 || kind === 6)
        return [self charactersAt:start count:size width:kind - 4];

    if (kind === 10 || kind === 12)
    {
        var array = [];

        for (var i = 0; i < size; i++)
            array.push([self object:[self numberAt:start + i * _referenceSize length:_referenceSize]]);

        return array;
    }

    if (kind === 13)
    {
        var dictionary = [CPMutableDictionary dictionary];

        for (var i = 0; i < size; i++)
            [dictionary setObject:[self object:[self numberAt:start + (size + i) * _referenceSize length:_referenceSize]]
                           forKey:[self object:[self numberAt:start + i * _referenceSize length:_referenceSize]]];

        return dictionary;
    }

    throw new Error("no such kind of object");
}

- (CPString)charactersAt:(int)place count:(int)count width:(int)width
{
    var characters = [];

    for (var i = 0; i < count; i++)
        characters.push(String.fromCharCode([self numberAt:place + i * width length:width]));

    return characters.join("");
}

@end
