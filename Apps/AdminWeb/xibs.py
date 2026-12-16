#!/usr/bin/env python3
# The browser app's XIBs (Resources/), made from the desktop app's
# (../Admin): less what a page has none of, and with what nib2cib and AppKit
# 1.3.1 need otherwise. After a change to one of the desktop's:
#
#   Apps/AdminWeb/xibs.py && NIB2CIB=1 Apps/AdminWeb/build.sh
#
# Copyright (C) 2026 FreeCloudKit contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
import os
import re

here = os.path.dirname(os.path.abspath(__file__))
A = os.path.join(here, '../Admin/')
R = os.path.join(here, 'Resources/')


def rd(n): return open(A+n+'.xib').read()
def wr(n,t):
    t=t.replace('<deployment identifier="macosx"/>','<deployment version="101200" identifier="macosx"/>')  # else ibtool writes a nib nib2cib cannot read
    t=t.replace(' customObjectInstantitationMethod="direct"','')  # nib2cib stops at the menu's
    open(R+n+'.xib','w').write(t)
def drop_table_bindings(t):
    t=re.sub(r' *<binding destination="\w+" name="content" keyPath="arrangedObjects" id="\w+"/>\n','',t)
    t=re.sub(r' *<binding destination="\w+" name="selectionIndexes"[^\n]*\n','',t)
    return re.sub(r' *<connections>\n *</connections>\n','',t)
for n in ('TenantsView','ContainersView','DeploySheet'): wr(n,drop_table_bindings(rd(n)))
wr('MoveSheet',rd('MoveSheet'))
t=rd('MainWindow').replace(' frameAutosaveName="FCAMainWindow"','')
wr('MainWindow',t)
# The menu
t=rd('MainMenu')
def item(t,id):
    s=re.sub(r' *<menuItem [^>]*id="%s"(?:/>\n|>.*?\n {28}</menuItem>\n)'%id,'',t,count=1,flags=re.S)
    assert s!=t,id; return s
for id in ('checkForUpdates','appSeparator1','hide','quit','connect','fileSeparator2','close'): t=item(t,id)
s=re.sub(r' {16}<menuItem title="Window" id="windowMenuItem">.*?\n {16}</menuItem>\n','',t,flags=re.S); assert s!=t; t=s
t=t.replace('title="New Container…" keyEquivalent="n"','title="New Container…"').replace('title="Save Schema As…"','title="Save Schema"')
s=re.sub(r'(title="New Tenant") keyEquivalent="n"( id="newTenant">\n) *<modifierMask[^\n]*\n',r'\1\2',t); assert s!=t; t=s
wr('MainMenu',t)
# The panel
t=rd('ConnectPanel')
def view(t,tag,id):
    s=re.sub(r' {20}<%s [^>]*id="%s">.*?\n {20}</%s>\n'%(tag,id,tag),'',t,flags=re.S); assert s!=t,id; return s
for tag,id in (('textField','serverField'),('textField','codeLabel'),('button','openPage'),('button','quit')): t=view(t,tag,id)
for p in ('serverField','codeLabel','openPageButton'): t=re.sub(r' *<outlet property="%s"[^\n]*\n'%p,'',t)
t=t.replace('<outlet property="window" destination="panel" id="windowOutlet"/>\n','<outlet property="window" destination="panel" id="windowOutlet"/>\n                <outlet property="serverLabel" destination="serverLabel" id="serverLabelOutlet"/>\n')
t=t.replace('title="Server:"','title=""').replace('alignment="right" title=""','alignment="left" title=""')
t=t.replace('<rect key="frame" x="20" y="184" width="70" height="17"/>','<rect key="frame" x="20" y="124" width="440" height="17"/>')
t=t.replace('<rect key="frame" x="98" y="118" width="362" height="54"/>','<rect key="frame" x="20" y="56" width="440" height="54"/>')
t=t.replace('width="480" height="230"','width="480" height="160"').replace('title="Connect to a FreeCloudKit Server"','title="FreeCloudKit"').replace('title="Connect"','title="Sign In"')
wr('ConnectPanel',t)
