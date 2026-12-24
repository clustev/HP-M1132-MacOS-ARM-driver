#import <Cocoa/Cocoa.h>

static NSString *const Driver = @"/Library/PrinterApplications/HP-M1132/bin/hp-m1132-printer-app";
static NSString *const Helper = @"/Library/PrinterApplications/HP-M1132/bin/hp-m1132-configure";

typedef void (^Completion)(int, NSString *);

// Capture both streams without blocking the AppKit thread. Only read-only
// probes have a deadline. Never interrupt a queue replacement halfway through.
static void execute(NSString *path, NSArray<NSString *> *args, int seconds, Completion finish) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            NSTask *task = [NSTask new];
            task.executableURL = [NSURL fileURLWithPath:path];
            task.arguments = args;
            NSPipe *pipe = [NSPipe pipe];
            task.standardOutput = pipe;
            task.standardError = pipe;
            task.standardInput = [NSFileHandle fileHandleWithNullDevice];
            NSError *error = nil;
            int code = -1;
            NSString *message;
            if ([task launchAndReturnError:&error]) {
                if (seconds > 0) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)seconds * NSEC_PER_SEC),
                                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                        if (task.running) [task terminate];
                    });
                }
                NSData *output = [pipe.fileHandleForReading readDataToEndOfFile];
                [task waitUntilExit];
                code = task.terminationStatus;
                message = [[NSString alloc] initWithData:output encoding:NSUTF8StringEncoding];
            } else {
                message = error.localizedDescription;
            }
            NSString *reply = [message stringByTrimmingCharactersInSet:
                               NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
            dispatch_async(dispatch_get_main_queue(), ^{ finish(code, reply); });
        }
    });
}

// AppleScript only handles the macOS authorization request. Data arrives as
// separate arguments. The Windows password is never part of this command.
static void authorize(NSArray<NSString *> *args, Completion finish) {
    NSString *script = @"on run argv\n"
                        "set cmd to quoted form of (item 1 of argv)\n"
                        "repeat with i from 2 to count of argv\n"
                        "set cmd to cmd & space & quoted form of (item i of argv)\n"
                        "end repeat\n"
                        "return do shell script cmd with administrator privileges\n"
                        "end run";
    execute(@"/usr/bin/osascript", [@[@"-e",script,Helper] arrayByAddingObjectsFromArray:args], 0, finish);
}

static NSTextField *label(NSView *view, NSString *text, CGFloat x, CGFloat y,
                          CGFloat w, CGFloat h, BOOL hint) {
    NSTextField *l = [NSTextField wrappingLabelWithString:text];
    l.frame = NSMakeRect(x,y,w,h);
    l.textColor = hint ? NSColor.secondaryLabelColor : NSColor.labelColor;
    l.font = [NSFont systemFontOfSize:hint ? 12 : 13];
    [view addSubview:l];
    return l;
}

static NSTextField *field(NSView *view, NSString *title, NSString *placeholder, CGFloat y) {
    label(view, title, 0, y+2, 130, 20, NO);
    NSTextField *f = [[NSTextField alloc] initWithFrame:NSMakeRect(132,y,366,25)];
    f.placeholderString = placeholder;
    [(NSTextFieldCell *)f.cell setUsesSingleLineMode:YES];
    f.lineBreakMode = NSLineBreakByClipping;
    f.accessibilityLabel = title;
    [view addSubview:f];
    return f;
}

static NSString *trim(NSTextField *f) {
    return [f.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static void installMenu(void) {
    NSMenu *bar = [NSMenu new];
    NSMenu *app = [NSMenu new];
    [bar addItem:[NSMenuItem new]];
    [bar itemAtIndex:0].submenu = app;
    [app addItemWithTitle:@"Закрыть окно" action:@selector(performClose:) keyEquivalent:@"w"];
    [app addItemWithTitle:@"Завершить HP M1132 Driver" action:@selector(terminate:) keyEquivalent:@"q"];
    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Правка"];
    [bar addItem:[NSMenuItem new]];
    [bar itemAtIndex:1].submenu = edit;
    [edit addItemWithTitle:@"Отменить" action:@selector(undo:) keyEquivalent:@"z"];
    [edit addItemWithTitle:@"Вырезать" action:@selector(cut:) keyEquivalent:@"x"];
    [edit addItemWithTitle:@"Скопировать" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"Вставить" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"Выбрать всё" action:@selector(selectAll:) keyEquivalent:@"a"];
    NSApp.mainMenu = bar;
}

@interface Setup : NSObject <NSApplicationDelegate,NSWindowDelegate> {
    NSWindow *window;
    NSSegmentedControl *mode;
    NSArray<NSView *> *panes;
    NSTextField *raw, *server, *share, *login, *status;
    NSPopUpButton *usb;
    NSButton *guest, *apply, *scan, *manage;
    NSProgressIndicator *spinner;
    NSUInteger generation;
    BOOL committing;
}
- (void)build;
- (int)selfTest;
@end

@implementation Setup
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    [self build];
    [window center];
    [window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app { return YES; }
- (BOOL)windowShouldClose:(NSWindow *)sender { return !committing; }
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app {
    return committing ? NSTerminateCancel : NSTerminateNow;
}

- (void)build {
    window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,560,426)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.delegate = self;
    window.title = @"HP M1132 Driver";
    NSView *body = window.contentView;
    NSImageView *icon = [[NSImageView alloc] initWithFrame:NSMakeRect(24,342,66,66)];
    icon.image = NSApp.applicationIconImage;
    [body addSubview:icon];
    NSTextField *heading = label(body,@"HP LaserJet M1132",101,374,420,26,NO);
    heading.font = [NSFont systemFontOfSize:20 weight:NSFontWeightSemibold];
    label(body,@"Выберите способ подключения принтера",101,351,420,20,YES);
    mode = [NSSegmentedControl segmentedControlWithLabels:@[@"USB",@"RAW 9100",@"Windows (SMB)"]
         trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(switchMode:)];
    mode.frame = NSMakeRect(26,299,508,32);
    mode.segmentDistribution = NSSegmentDistributionFillEqually;
    [body addSubview:mode];
    NSMutableArray *views = [NSMutableArray array];
    for (int i=0; i<3; i++) {
        NSView *panel = [[NSView alloc] initWithFrame:NSMakeRect(31,99,498,185)];
        [views addObject:panel];
        [body addSubview:panel];
    }
    panes = views;
    label(panes[0],@"Включите МФУ и подключите его к Mac по USB.",0,145,498,22,NO);
    usb = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(-3,106,502,30) pullsDown:NO];
    usb.accessibilityLabel = @"Принтер USB";
    [panes[0] addSubview:usb];
    scan = [NSButton buttonWithTitle:@"Повторить поиск" target:self action:@selector(findUSB:)];
    scan.frame = NSMakeRect(-6,65,161,32);
    [panes[0] addSubview:scan];
    label(panes[0],@"Для поиска и настройки macOS может запросить права администратора.",0,8,498,44,YES);
    raw = field(panes[1],@"Адрес сервера",@"192.168.1.1",144);
    raw.stringValue = @"192.168.1.1";
    label(panes[1],@"Введите IP-адрес или имя сервера печати без порта. Для IPv6 используйте квадратные скобки, например [fd00::1].",0,69,498,60,YES);
    label(panes[1],@"Порт 9100 проверяется при нажатии «Настроить».",0,19,498,24,YES);
    server = field(panes[2],@"Сервер Windows",@"PC01 или 192.168.1.10",155);
    share = field(panes[2],@"Имя ресурса",@"HP1132",119);
    login = field(panes[2],@"Пользователь",@"PC01\\ivan или DOMAIN\\ivan",83);
    guest = [NSButton checkboxWithTitle:@"Без входа" target:self action:@selector(changeGuest:)];
    guest.frame = NSMakeRect(130,50,298,23);
    [panes[2] addSubview:guest];
    label(panes[2],@"Пароль запрашивается отдельно. Профиль хранится в системной Связке ключей и используется для всех заданий этой очереди.",0,0,498,43,YES);
    status = label(body,@"",31,54,500,40,YES);
    status.selectable = YES;
    spinner = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(370,25,18,18)];
    spinner.style = NSProgressIndicatorStyleSpinning;
    spinner.displayedWhenStopped = NO;
    [body addSubview:spinner];
    apply = [NSButton buttonWithTitle:@"Настроить" target:self action:@selector(submit:)];
    apply.frame = NSMakeRect(392,16,144,36);
    apply.keyEquivalent = @"\r";
    [body addSubview:apply];
    manage = [NSButton buttonWithTitle:@"Открыть управление" target:self action:@selector(openPrinter:)];
    manage.frame = NSMakeRect(24,16,190,36);
    manage.hidden = YES;
    [body addSubview:manage];
    mode.selectedSegment = 0;
    [self switchMode:nil];
}

- (void)openPrinter:(id)sender {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"http://localhost:8132/"]];
}

- (void)changeGuest:(id)sender {
    login.enabled = guest.state != NSControlStateValueOn && !committing;
}

- (void)setBusy:(BOOL)busy message:(NSString *)message {
    status.stringValue = message;
    status.textColor = NSColor.secondaryLabelColor;
    status.toolTip = nil;
    mode.enabled = !committing;
    scan.enabled = usb.enabled = apply.enabled = !busy;
    raw.enabled = !busy;
    server.enabled = share.enabled = guest.enabled = !committing;
    [self changeGuest:nil];
    if (busy) [spinner startAnimation:nil]; else [spinner stopAnimation:nil];
    if (busy) manage.hidden = YES;
    BOOL needsScan = mode.selectedSegment == 0 && usb.numberOfItems == 0;
    apply.title = needsScan ? @"Найти принтер" : @"Настроить";
    scan.hidden = usb.hidden = usb.numberOfItems == 0;
}

- (void)switchMode:(id)sender {
    generation++;
    [window makeFirstResponder:nil];
    for (NSInteger i=0; i<3; i++) panes[i].hidden = i != mode.selectedSegment;
    [self setBusy:NO message:@""];
    manage.hidden = YES;
    if (mode.selectedSegment == 1) [raw selectText:nil];
    if (mode.selectedSegment == 2) [server selectText:nil];
}

- (void)failure:(NSString *)message {
    [self setBusy:NO message:message.length ? message : @"Не удалось настроить принтер."];
    status.textColor = NSColor.systemRedColor;
    status.toolTip = message;
}

- (void)findUSB:(id)sender {
    NSUInteger token = ++generation;
    [self setBusy:YES message:@"Поиск подключённых принтеров…"];
    authorize(@[@"--list-usb"], ^(int code, NSString *reply) {
        if (token != self->generation) return;
        [self->usb removeAllItems];
        if (code) { [self failure:reply]; return; }
        for (NSString *line in [reply componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet])
            if ([line hasPrefix:@"usb://"]) [self->usb addItemWithTitle:line];
        if (!self->usb.numberOfItems) { [self failure:@"HP M1132 не найден. Проверьте подключение USB."]; return; }
        [self setBusy:NO message:@"Выберите принтер и нажмите «Настроить»."];
    });
}

- (void)configure:(NSArray<NSString *> *)args {
    committing = YES;
    [self setBusy:YES message:@"Настройка очереди печати…"];
    authorize(args, ^(int code, NSString *reply) {
        self->committing = NO;
        if (code) { [self failure:reply]; return; }
        [self setBusy:NO message:@"Принтер HP LaserJet M1132 Native настроен. Напечатайте пробную страницу."];
        self->manage.hidden = NO;
    });
}

- (void)submit:(id)sender {
    if (!apply.enabled) return;
    if (mode.selectedSegment == 0) {
        if (!usb.numberOfItems) { [self findUSB:nil]; return; }
        [self configure:@[usb.titleOfSelectedItem, @"USB Direct"]];
    } else if (mode.selectedSegment == 2) {
        NSString *user = guest.state == NSControlStateValueOn ? @"" : trim(login);
        if (!trim(server).length || !trim(share).length || (!user.length && guest.state != NSControlStateValueOn)) {
            [self failure:@"Укажите сервер, общий принтер и пользователя либо выберите «Без входа»."];
            return;
        }
        [self configure:@[@"windows-smb", @"Windows SMB", trim(server), trim(share), user]];
    } else {
        NSString *host = trim(raw);
        if (!host.length) { [self failure:@"Введите адрес сервера печати."]; return; }
        NSString *uri = [NSString stringWithFormat:@"m1132raw://%@:9100",host];
        NSArray *args = @[uri,@"RAW print server"];
        NSUInteger token = ++generation;
        [self setBusy:YES message:@"Проверка TCP 9100…"];
        execute(Driver, @[@"--check-raw",uri], 3, ^(int code, NSString *message) {
            if (token != self->generation) return;
            if (code) { [self failure:@"Проверьте адрес. Порт указывать не нужно. IPv6 вводите как [fd00::1]."]; return; }
            NSString *address = [host hasPrefix:@"["] ? [host substringWithRange:NSMakeRange(1,host.length-2)] : host;
            execute(@"/usr/bin/nc", @[@"-z",@"-G",@"2",address,@"9100"], 3, ^(int rc, NSString *unused) {
                if (token != self->generation) return;
                if (!rc) { [self configure:args]; return; }
                [self setBusy:NO message:@""];
                NSAlert *alert = [NSAlert new];
                alert.messageText = @"Сервер не отвечает на порту 9100";
                alert.informativeText = @"Проверьте адрес или продолжите настройку без подключения.";
                [alert addButtonWithTitle:@"Проверить адрес"];
                [alert addButtonWithTitle:@"Всё равно настроить"];
                [alert beginSheetModalForWindow:self->window completionHandler:^(NSModalResponse result) {
                    if (result == NSAlertSecondButtonReturn && token == self->generation) [self configure:args];
                }];
            });
        });
    }
}

// Exercise the actual AppKit field editor on the macOS build runner. No
// printer, privilege dialog, external process or network access is needed.
- (int)selfTest {
    [self build];
    [window makeKeyAndOrderFront:nil];
    NSString *address = @"192.168.77.200";
    double worstKey = 0, worstSwitch = 0;
    for (NSInteger n=0; n<10; n++) {
        for (NSInteger i=0; i<3; i++) {
            double start = NSProcessInfo.processInfo.systemUptime;
            mode.selectedSegment = i;
            [self switchMode:nil];
            [window displayIfNeeded];
            worstSwitch = MAX(worstSwitch, NSProcessInfo.processInfo.systemUptime - start);
            if (panes[i].hidden || !apply.enabled) return 1;
            if (i != 1) continue;
            NSTextView *editor = (NSTextView *)raw.currentEditor;
            if (!editor) return 2;
            [editor selectAll:nil];
            for (NSUInteger j=0; j<address.length; j++) {
                NSString *character = [address substringWithRange:NSMakeRange(j,1)];
                start = NSProcessInfo.processInfo.systemUptime;
                [editor insertText:character replacementRange:editor.selectedRange];
                [window displayIfNeeded];
                worstKey = MAX(worstKey, NSProcessInfo.processInfo.systemUptime - start);
            }
            if (![editor.string isEqualToString:address]) return 3;
        }
        if (![raw.stringValue isEqualToString:address]) return 4;
    }
    printf("AppKit smoke: 30 switches, %lu inserted characters, max switch %.1f ms, max input %.1f ms\n",
           (unsigned long)address.length * 10, worstSwitch * 1000, worstKey * 1000);
    return worstKey >= 1.0 || worstSwitch >= 1.0 ? 5 : 0;
}
@end

// Separate console-user process. Only stdout goes to the keychain writer.
static int askPassword(NSString *target, NSString *user) {
    NSAlert *prompt = [NSAlert new];
    prompt.messageText = @"Пароль Windows";
    prompt.informativeText = [NSString stringWithFormat:@"%@\n%@",target,user];
    NSSecureTextField *password = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(0,0,320,26)];
    password.placeholderString = @"Пароль учётной записи";
    prompt.accessoryView = password;
    [prompt addButtonWithTitle:@"Сохранить"];
    [prompt addButtonWithTitle:@"Отмена"];
    prompt.window.initialFirstResponder = password;
    [NSApp activateIgnoringOtherApps:YES];
    if ([prompt runModal] != NSAlertFirstButtonReturn) return 1;
    NSString *value = password.stringValue;
    if (!value.length || [value rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound)
        return 1;
    return puts(value.UTF8String) < 0 ? 1 : 0;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        installMenu();
        if (argc == 4 && !strcmp(argv[1], "--password"))
            return askPassword(@(argv[2]), @(argv[3]));
        __attribute__((objc_precise_lifetime)) Setup *delegate = [Setup new];
        if (argc == 2 && !strcmp(argv[1], "--self-test")) return [delegate selfTest];
        NSApp.delegate = delegate;
        [NSApp run];
    }
    return 0;
}
