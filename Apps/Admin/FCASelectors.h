// Selectors compared by name.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// Never with ==: GNUstep's runtime gives a selector made from a name (a
// XIB's action, a key binding's command) another pointer than the compiled
// @selector() of the same name.

#pragma once
#import <Foundation/Foundation.h>
#import <string.h>

static inline BOOL FCASameSelector(SEL a, SEL b)
{
  if (!a || !b) return !a && !b;
  return strcmp(sel_getName(a), sel_getName(b)) == 0;
}
