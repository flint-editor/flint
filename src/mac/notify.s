// flint on macOS: agents' notifications (src/app/agentnotify.s decides when). System banners through
// UNUserNotificationCenter, only in an app bundle (a bare build/flint has no bundle identifier, and the center
// refuses a process without one): the first asks the user for permission. A permission request's banner has
// "Allow once". The center may call its delegate off the main thread, so a click is only noted here
// (note_id, note_act) and mac_note_take hands it to flint's loop. The Dock tile's badge and a bounce need no
// permission and work in any build.
//
//   mac_notify(kind w0, title x1, body x2, id x3, sound w4)   kind 0 finished, 1 permission, 2 question, 3 error
//   mac_badge(n w0)                                           the Dock badge: n, none for 0
//   mac_bounce()                                              the Dock icon bounces once
//   mac_note_take(buf x0 512) -> x8 0 none, 1 opened, 2 Allow once; buf: the banner's id
.include "mac.inc"

.macro SEL reg, name
    adrp \reg, Ls_\name@PAGE
    ldr \reg, [\reg, Ls_\name@PAGEOFF]
.endm
.macro CLS reg, name
    adrp \reg, Lc_\name@PAGE
    ldr \reg, [\reg, Lc_\name@PAGEOFF]
.endm
.macro MSG sel
    SEL x1, \sel
    bl _objc_msgSend
.endm
.macro LDX reg, sym
    adrp \reg, \sym@PAGE
    ldr \reg, [\reg, \sym@PAGEOFF]
.endm
.macro STX reg, sym, tmp=x16
    adrp \tmp, \sym@PAGE
    str \reg, [\tmp, \sym@PAGEOFF]
.endm
.macro XENTRY size=0
    STX x28, g_xsp
    ENTER \size
.endm
.macro XLEAVE
    LEAVE
    XRET
.endm
// an NSString of a cstr in \reg (x0 the result)
.macro NSSTR reg
    mov x2, \reg
    CLS x0, NSString
    MSG stringWithUTF8String_
.endm

.zerofill __DATA,__bss,n_state,4,2      // 0 not tried, 1 ready, -1 no bundle
.zerofill __DATA,__bss,n_center,8,3
.zerofill __DATA,__bss,n_del,8,3
.zerofill __DATA,__bss,note_act,4,2
.zerofill __DATA,__bss,note_id,512,3
.zerofill __DATA,__bss,n_num,32,3

.text

// n_init() -> w0 1 when banners can go
n_init:
    ENTER
    adrp x9, n_state@PAGE
    ldr w0, [x9, n_state@PAGEOFF]
    cmp w0, #0
    b.ne 8f
    CLS x0, NSBundle
    MSG mainBundle
    MSG bundleIdentifier
    cbz x0, 7f
    CLS x0, UNUserNotificationCenter
    MSG currentNotificationCenter
    cbz x0, 7f
    bl _objc_retain
    STX x0, n_center
    // its delegate: the banners show while flint is in front too (agentnotify.s asks for those itself)
    adrp x0, s_NSObject@PAGE
    add x0, x0, s_NSObject@PAGEOFF
    bl _objc_getClass
    mov x20, x0
    adrp x0, s_cls@PAGE
    add x0, x0, s_cls@PAGEOFF
    bl _objc_getClass
    cbnz x0, 1f
    mov x0, x20
    adrp x1, s_cls@PAGE
    add x1, x1, s_cls@PAGEOFF
    mov x2, #0
    bl _objc_allocateClassPair
    mov x19, x0
    SEL x1, willPresent
    adrp x2, d_will@PAGE
    add x2, x2, d_will@PAGEOFF
    adrp x3, t_v4@PAGE
    add x3, x3, t_v4@PAGEOFF
    bl _class_addMethod
    mov x0, x19
    SEL x1, didReceive
    adrp x2, d_did@PAGE
    add x2, x2, d_did@PAGEOFF
    adrp x3, t_v4@PAGE
    add x3, x3, t_v4@PAGEOFF
    bl _class_addMethod
    mov x0, x19
    bl _objc_registerClassPair
    mov x0, x19
1:  MSG new
    STX x0, n_del
    mov x2, x0
    LDX x0, n_center
    MSG setDelegate_
    // permission (alert, sound, badge), asked once by the system
    LDX x0, n_center
    mov x2, #7
    adrp x3, blk_noop@PAGE
    add x3, x3, blk_noop@PAGEOFF
    MSG requestAuthorizationWithOptions_completionHandler_
    // the permission banner's category: Allow once
    adrp x19, s_allow@PAGE
    add x19, x19, s_allow@PAGEOFF
    NSSTR x19
    mov x20, x0
    adrp x19, s_allow_title@PAGE
    add x19, x19, s_allow_title@PAGEOFF
    NSSTR x19
    mov x3, x0
    mov x2, x20
    mov x4, #0
    CLS x0, UNNotificationAction
    MSG actionWithIdentifier_title_options_
    mov x2, x0
    CLS x0, NSArray
    MSG arrayWithObject_
    mov x21, x0
    adrp x19, s_perm@PAGE
    add x19, x19, s_perm@PAGEOFF
    NSSTR x19
    mov x20, x0
    CLS x0, NSArray
    MSG array
    mov x4, x0
    mov x2, x20
    mov x3, x21
    mov x5, #0
    CLS x0, UNNotificationCategory
    MSG categoryWithIdentifier_actions_intentIdentifiers_options_
    mov x2, x0
    CLS x0, NSSet
    MSG setWithObject_
    mov x2, x0
    LDX x0, n_center
    MSG setNotificationCategories_
    mov w0, #1
    adrp x9, n_state@PAGE
    str w0, [x9, n_state@PAGEOFF]
    LEAVE
    ret
7:  mov w0, #-1
    adrp x9, n_state@PAGE
    str w0, [x9, n_state@PAGEOFF]
8:  cmp w0, #1
    cset w0, eq
    LEAVE
    ret

// mac_notify(kind w0, title x1, body x2, id x3, sound w4)
FN mac_notify
    XENTRY 16
    mov w19, w0
    mov x20, x1
    mov x21, x2
    mov x22, x3
    mov w23, w4
    bl _objc_autoreleasePoolPush
    str x0, [sp]
    bl n_init
    cbz w0, 9f
    CLS x0, UNMutableNotificationContent
    MSG new
    mov x24, x0
    NSSTR x20
    mov x2, x0
    mov x0, x24
    MSG setTitle_
    NSSTR x21
    mov x2, x0
    mov x0, x24
    MSG setBody_
    cbz w23, 1f
    CLS x0, UNNotificationSound
    MSG defaultSound
    mov x2, x0
    mov x0, x24
    MSG setSound_
1:  cmp w19, #1
    b.ne 2f
    adrp x9, s_perm@PAGE
    add x9, x9, s_perm@PAGEOFF
    NSSTR x9
    mov x2, x0
    mov x0, x24
    MSG setCategoryIdentifier_
2:  NSSTR x22
    mov x2, x0
    mov x3, x24
    mov x4, #0
    CLS x0, UNNotificationRequest
    MSG requestWithIdentifier_content_trigger_
    mov x2, x0
    mov x3, #0
    LDX x0, n_center
    MSG addNotificationRequest_withCompletionHandler_
    mov x0, x24
    MSG release
9:  ldr x0, [sp]
    bl _objc_autoreleasePoolPop
    XLEAVE

// mac_badge(n w0)
FN mac_badge
    XENTRY 16
    mov w19, w0
    bl _objc_autoreleasePoolPush
    str x0, [sp]
    mov x20, #0
    cbz w19, 2f
    adrp x9, n_num@PAGE         // the number, as text
    add x9, x9, n_num@PAGEOFF
    add x10, x9, #31
    strb wzr, [x10]
    mov w11, #10
1:  udiv w12, w19, w11
    msub w13, w12, w11, w19
    add w13, w13, #'0'
    sub x10, x10, #1
    strb w13, [x10]
    mov w19, w12
    cbnz w19, 1b
    NSSTR x10
    mov x20, x0
2:  CLS x0, NSApplication
    MSG sharedApplication
    MSG dockTile
    mov x2, x20
    MSG setBadgeLabel_
    ldr x0, [sp]
    bl _objc_autoreleasePoolPop
    XLEAVE

// mac_bounce()
FN mac_bounce
    XENTRY
    CLS x0, NSApplication
    MSG sharedApplication
    mov x2, #10                 // NSInformationalRequest: once
    MSG requestUserAttention_
    XLEAVE

// mac_note_take(buf x0) -> x8 0 none, 1 opened, 2 Allow once
FN mac_note_take
    adrp x9, note_act@PAGE
    add x9, x9, note_act@PAGEOFF
    ldar w8, [x9]
    cbz w8, 9f
    adrp x10, note_id@PAGE
    add x10, x10, note_id@PAGEOFF
    mov x11, #0
1:  ldrb w12, [x10, x11]
    strb w12, [x0, x11]
    add x11, x11, #1
    cbz w12, 2f
    cmp x11, #511
    b.lo 1b
    strb wzr, [x0, x11]
2:  stlr wzr, [x9]
9:  XRET

// d_will(self, _cmd, center, notification, handler): shown as a banner, with its sound and in the list
d_will:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x0, x4
    mov x1, #(1 << 4) | (1 << 3) | (1 << 1)
    ldr x9, [x0, #16]
    blr x9
    ldp x29, x30, [sp], #16
    ret

// d_did(self, _cmd, center, response, handler): the click noted for flint's loop; the handler called
d_did:
    ENTER
    mov x19, x3
    mov x20, x4
    mov x0, x19
    MSG actionIdentifier
    MSG UTF8String
    mov w21, #1
    cbz x0, 1f
    adrp x1, s_allow@PAGE
    add x1, x1, s_allow@PAGEOFF
    bl _strcmp
    cbnz w0, 1f
    mov w21, #2
1:  mov x0, x19
    MSG notification
    MSG request
    MSG identifier
    MSG UTF8String
    cbz x0, 3f
    adrp x10, note_id@PAGE
    add x10, x10, note_id@PAGEOFF
    mov x11, #0
2:  ldrb w12, [x0, x11]
    strb w12, [x10, x11]
    add x11, x11, #1
    cbz w12, 3f
    cmp x11, #511
    b.lo 2b
    strb wzr, [x10, x11]
3:  adrp x9, note_act@PAGE
    add x9, x9, note_act@PAGEOFF
    stlr w21, [x9]
    mov x0, x20
    ldr x9, [x0, #16]
    blr x9
    LEAVE
    ret

blk_invoke:
    ret

.section __DATA,__data
.p2align 3
blk_noop:                       // a global block that does nothing (the authorization's completion)
    .quad __NSConcreteGlobalBlock
    .long 1 << 28, 0
    .quad blk_invoke
    .quad blk_desc
blk_desc:
    .quad 0, 32

.section __TEXT,__cstring,cstring_literals
s_NSObject: .asciz "NSObject"
s_cls: .asciz "FlintNoteDelegate"
s_allow: .asciz "allow"
s_allow_title: .asciz "Allow once"
s_perm: .asciz "flint.permission"
t_v4: .asciz "v@:@@@?"

.macro DEFSEL name, str
    .section __TEXT,__objc_methname,cstring_literals
Lsn_\name: .asciz "\str"
    .section __DATA,__objc_selrefs,literal_pointers,no_dead_strip
    .p2align 3
Ls_\name: .quad Lsn_\name
.endm
DEFSEL stringWithUTF8String_, "stringWithUTF8String:"
DEFSEL mainBundle, "mainBundle"
DEFSEL bundleIdentifier, "bundleIdentifier"
DEFSEL currentNotificationCenter, "currentNotificationCenter"
DEFSEL new, "new"
DEFSEL release, "release"
DEFSEL setDelegate_, "setDelegate:"
DEFSEL requestAuthorizationWithOptions_completionHandler_, "requestAuthorizationWithOptions:completionHandler:"
DEFSEL actionWithIdentifier_title_options_, "actionWithIdentifier:title:options:"
DEFSEL arrayWithObject_, "arrayWithObject:"
DEFSEL array, "array"
DEFSEL categoryWithIdentifier_actions_intentIdentifiers_options_, "categoryWithIdentifier:actions:intentIdentifiers:options:"
DEFSEL setWithObject_, "setWithObject:"
DEFSEL setNotificationCategories_, "setNotificationCategories:"
DEFSEL setTitle_, "setTitle:"
DEFSEL setBody_, "setBody:"
DEFSEL defaultSound, "defaultSound"
DEFSEL setSound_, "setSound:"
DEFSEL setCategoryIdentifier_, "setCategoryIdentifier:"
DEFSEL requestWithIdentifier_content_trigger_, "requestWithIdentifier:content:trigger:"
DEFSEL addNotificationRequest_withCompletionHandler_, "addNotificationRequest:withCompletionHandler:"
DEFSEL sharedApplication, "sharedApplication"
DEFSEL dockTile, "dockTile"
DEFSEL setBadgeLabel_, "setBadgeLabel:"
DEFSEL requestUserAttention_, "requestUserAttention:"
DEFSEL actionIdentifier, "actionIdentifier"
DEFSEL UTF8String, "UTF8String"
DEFSEL notification, "notification"
DEFSEL request, "request"
DEFSEL identifier, "identifier"
DEFSEL willPresent, "userNotificationCenter:willPresentNotification:withCompletionHandler:"
DEFSEL didReceive, "userNotificationCenter:didReceiveNotificationResponse:withCompletionHandler:"

.macro DEFCLS name
    .section __DATA,__objc_classrefs,regular,no_dead_strip
    .p2align 3
Lc_\name: .quad _OBJC_CLASS_$_\name
.endm
DEFCLS NSString
DEFCLS NSBundle
DEFCLS NSArray
DEFCLS NSSet
DEFCLS NSApplication
DEFCLS UNUserNotificationCenter
DEFCLS UNNotificationAction
DEFCLS UNNotificationCategory
DEFCLS UNMutableNotificationContent
DEFCLS UNNotificationSound
DEFCLS UNNotificationRequest
