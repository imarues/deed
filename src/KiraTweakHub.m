#import "KiraTweakHub.h"
#import <dlfcn.h>

static NSString *KTHDefaultsKey(NSString *name) {
    return [NSString stringWithFormat:@"KTH.Enabled.%@", name];
}

@implementation KTHDylibItem
@end

@interface KTHPanelVC : UIViewController <UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate>
@end

@interface KiraTweakHub ()
@property(nonatomic, strong) NSMutableArray<KTHDylibItem *> *itemsStorage;
@property(nonatomic, strong) NSMapTable<NSString *, NSValue *> *loadedHandles;
@property(nonatomic, strong) NSHashTable<UIWindow *> *gestureWindows;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *pendingState;
@end

@implementation KiraTweakHub

+ (instancetype)sharedHub {
    static KiraTweakHub *hub;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ hub = [KiraTweakHub new]; });
    return hub;
}

- (instancetype)init {
    if ((self = [super init])) {
        _itemsStorage = [NSMutableArray array];
        _loadedHandles = [NSMapTable strongToStrongObjectsMapTable];
        _gestureWindows = [NSHashTable weakObjectsHashTable];
        _pendingState = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)bootstrap {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self rescan];
        [self installThreeFingerGestureIfNeeded];
        [self loadSavedTweaksAtStartup];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(handleSceneActivation:) name:UISceneDidActivateNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(handleSceneActivation:) name:UIApplicationDidBecomeActiveNotification object:nil];
    });
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Discovery

- (NSArray<NSString *> *)scanRoots {
    NSString *root = NSBundle.mainBundle.bundlePath;
    return @[
        root,
        [root stringByAppendingPathComponent:@"TweaksDylibs.bundle/dylibs"],
        [root stringByAppendingPathComponent:@"FireSocial.bundle/dylibs"],
        [root stringByAppendingPathComponent:@"Frameworks"],
        [root stringByAppendingPathComponent:@"PlugIns"],
        [root stringByAppendingPathComponent:@"Frameworks/dylibs"]
    ];
}

- (BOOL)isIgnoredDylibName:(NSString *)name {
    static NSSet *ignored;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        ignored = [NSSet setWithArray:@[
            @"KiraTweakHub.dylib",
            @"libobjc.A.dylib",
            @"libswiftCore.dylib",
            @"libswiftUIKit.dylib",
            @"libswiftFoundation.dylib",
            @"libSystem.B.dylib",
            @"libc++.1.dylib"
        ]];
    });
    return [ignored containsObject:name];
}

- (NSArray<NSString *> *)discoverDylibs {
    NSMutableOrderedSet<NSString *> *found = [NSMutableOrderedSet orderedSet];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *bundleRoot = NSBundle.mainBundle.bundlePath;

    for (NSString *root in [self scanRoots]) {
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:root isDirectory:&isDir] || !isDir) continue;
        NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:root];
        NSString *relative = nil;
        while ((relative = enumerator.nextObject)) {
            NSString *full = [root stringByAppendingPathComponent:relative];
            BOOL childDir = NO;
            if (![fm fileExistsAtPath:full isDirectory:&childDir] || childDir) continue;
            if (![relative.pathExtension.lowercaseString isEqualToString:@"dylib"]) continue;
            if (![full hasPrefix:bundleRoot]) continue;
            if ([self isIgnoredDylibName:full.lastPathComponent]) continue;
            [found addObject:full];
        }
    }

    return [found.array sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        return [a.lastPathComponent localizedCaseInsensitiveCompare:b.lastPathComponent];
    }];
}

- (nullable NSString *)discoverPathForDylibName:(NSString *)name {
    for (NSString *path in [self discoverDylibs]) {
        if ([path.lastPathComponent isEqualToString:name]) return path;
    }
    return nil;
}

- (nullable NSString *)iconPathForDylib:(NSString *)dylibName path:(NSString *)path {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *dir = path.stringByDeletingLastPathComponent;
    NSString *stem = dylibName.stringByDeletingPathExtension;
    NSArray *names = @[
        stem,
        [stem stringByAppendingString:@"Icon"],
        [stem stringByAppendingString:@"-Icon"],
        @"icon",
        @"Icon"
    ];
    NSArray *exts = @[@"png", @"jpg", @"jpeg", @"webp"];

    for (NSString *name in names) {
        for (NSString *ext in exts) {
            NSString *p = [dir stringByAppendingPathComponent:[name stringByAppendingPathExtension:ext]];
            BOOL d = NO;
            if ([fm fileExistsAtPath:p isDirectory:&d] && !d) return p;
            NSString *retina = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@@2x.%@", name, ext]];
            if ([fm fileExistsAtPath:retina isDirectory:&d] && !d) return retina;
        }
    }
    return nil;
}

- (void)rescan {
    [self.itemsStorage removeAllObjects];
    for (NSString *path in [self discoverDylibs]) {
        NSString *name = path.lastPathComponent;
        KTHDylibItem *item = [KTHDylibItem new];
        item.name = name.stringByDeletingPathExtension;
        item.dylibName = name;
        item.path = path;
        item.available = [NSFileManager.defaultManager isReadableFileAtPath:path];
        item.iconPath = [self iconPathForDylib:name path:path];
        item.enabled = [[NSUserDefaults standardUserDefaults] boolForKey:KTHDefaultsKey(name)];
        [self.itemsStorage addObject:item];
    }
}

- (NSArray<KTHDylibItem *> *)items { return [self.itemsStorage copy]; }

#pragma mark - Runtime loading

- (void)loadSavedTweaksAtStartup {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        for (KTHDylibItem *item in self.itemsStorage.copy) {
            if (!item.available || ![[NSUserDefaults standardUserDefaults] boolForKey:KTHDefaultsKey(item.dylibName)]) continue;
            NSString *error = nil;
            BOOL ok = [self loadItem:item error:&error];
            if (!ok) {
                [[NSUserDefaults standardUserDefaults] setBool:NO forKey:KTHDefaultsKey(item.dylibName)];
                dispatch_async(dispatch_get_main_queue(), ^{ item.enabled = NO; });
            }
        }
        [[NSUserDefaults standardUserDefaults] synchronize];
    });
}

- (BOOL)loadItem:(KTHDylibItem *)item error:(NSString **)errorOut {
    if ([self.loadedHandles objectForKey:item.dylibName]) return YES;
    if (!item.path.length || ![NSFileManager.defaultManager isReadableFileAtPath:item.path]) {
        if (errorOut) *errorOut = [NSString stringWithFormat:@"%@ was not found.", item.dylibName];
        return NO;
    }

    dlerror();
    void *handle = dlopen(item.path.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
    if (!handle) {
        const char *message = dlerror();
        if (errorOut) *errorOut = message ? [NSString stringWithUTF8String:message] : @"dlopen failed.";
        return NO;
    }
    [self.loadedHandles setObject:[NSValue valueWithPointer:handle] forKey:item.dylibName];
    return YES;
}

#pragma mark - Pending state / Apply

- (void)setPendingEnabled:(BOOL)enabled forItem:(KTHDylibItem *)item {
    if (!item.available) return;
    self.pendingState[item.dylibName] = @(enabled);
    item.enabled = enabled;
}

- (void)applyAndRequestRestart:(void (^)(BOOL success, NSString * _Nullable message))completion {
    for (NSString *name in self.pendingState.copy) {
        BOOL enabled = self.pendingState[name].boolValue;
        [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:KTHDefaultsKey(name)];
    }
    [self.pendingState removeAllObjects];
    [[NSUserDefaults standardUserDefaults] synchronize];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (completion) completion(YES, @"Selections saved. Close the app, then reopen it to load all selected tweaks in one clean process.");
    });
}

#pragma mark - Three-finger open

- (void)handleSceneActivation:(NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self rescan];
        [self installThreeFingerGestureIfNeeded];
    });
}

- (void)installThreeFingerGestureIfNeeded {
    for (UIWindow *window in [self allWindows]) {
        if (!window.rootViewController || [self.gestureWindows containsObject:window]) continue;
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleThreeFingerTap:)];
        tap.numberOfTouchesRequired = 3;
        tap.numberOfTapsRequired = 1;
        tap.cancelsTouchesInView = NO;
        [window addGestureRecognizer:tap];
        [self.gestureWindows addObject:window];
    }
}

- (void)handleThreeFingerTap:(UITapGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateRecognized) [self showPanel];
}

- (NSArray<UIWindow *> *)allWindows {
    NSMutableArray *windows = [NSMutableArray array];
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            [windows addObjectsFromArray:((UIWindowScene *)scene).windows];
        }
    } else {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        if (UIApplication.sharedApplication.keyWindow) [windows addObject:UIApplication.sharedApplication.keyWindow];
#pragma clang diagnostic pop
    }
    return windows;
}

#pragma mark - Presentation

- (void)showPanel {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self rescan];
        UIViewController *top = [self topViewController];
        if (!top) return;
        KTHPanelVC *panel = [KTHPanelVC new];
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:panel];
        nav.modalPresentationStyle = UIModalPresentationPageSheet;
        if (@available(iOS 15.0, *)) {
            nav.sheetPresentationController.detents = @[[UISheetPresentationControllerDetent mediumDetent], [UISheetPresentationControllerDetent largeDetent]];
            nav.sheetPresentationController.prefersGrabberVisible = YES;
        }
        [top presentViewController:nav animated:YES completion:nil];
    });
}

- (UIViewController *)topViewController {
    UIWindow *window = nil;
    for (UIWindow *candidate in [self allWindows]) {
        if (!candidate.hidden && candidate.alpha > 0.01 && candidate.rootViewController) {
            if (candidate.isKeyWindow) { window = candidate; break; }
            if (!window) window = candidate;
        }
    }
    UIViewController *vc = window.rootViewController;
    while (vc) {
        UIViewController *next = vc.presentedViewController;
        if (!next && [vc isKindOfClass:UINavigationController.class]) next = [(UINavigationController *)vc visibleViewController];
        if (!next && [vc isKindOfClass:UITabBarController.class]) next = [(UITabBarController *)vc selectedViewController];
        if (!next || next == vc) break;
        vc = next;
    }
    return vc;
}

@end

#pragma mark - UI

@interface KTHPanelVC ()
@property(nonatomic, strong) UISearchBar *searchBar;
@property(nonatomic, strong) UITableView *tableView;
@property(nonatomic, strong) NSArray<KTHDylibItem *> *filtered;
@end

@implementation KTHPanelVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Kira Tweak Hub";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.filtered = KiraTweakHub.sharedHub.items;

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Apply & Restart" style:UIBarButtonItemStyleDone target:self action:@selector(applyRestart)];

    _searchBar = [UISearchBar new];
    _searchBar.placeholder = @"Search dylibs";
    _searchBar.delegate = self;
    _searchBar.autocorrectionType = UITextAutocorrectionTypeNo;
    _searchBar.translatesAutoresizingMaskIntoConstraints = NO;

    _tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    _tableView.translatesAutoresizingMaskIntoConstraints = NO;
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.rowHeight = 72.0;

    [self.view addSubview:_searchBar];
    [self.view addSubview:_tableView];
    [NSLayoutConstraint activateConstraints:@[
        [_searchBar.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [_searchBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_searchBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_tableView.topAnchor constraintEqualToAnchor:_searchBar.bottomAnchor],
        [_tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
    ]];
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)applyRestart {
    [KiraTweakHub.sharedHub applyAndRequestRestart:^(BOOL success, NSString *message) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:success ? @"Saved" : @"Error" message:message preferredStyle:UIAlertControllerStyleAlert];
        if (success) {
            [alert addAction:[UIAlertAction actionWithTitle:@"Close App" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
                // iOS has no supported self-relaunch API. Exit here; the user reopens the app.
                exit(0);
            }]];
            [alert addAction:[UIAlertAction actionWithTitle:@"Later" style:UIAlertActionStyleCancel handler:nil]];
        } else {
            [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        }
        [self presentViewController:alert animated:YES completion:nil];
    }];
}

- (void)refresh {
    [KiraTweakHub.sharedHub rescan];
    self.filtered = KiraTweakHub.sharedHub.items;
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.filtered.count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"KTHDylibCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];

    KTHDylibItem *item = self.filtered[indexPath.row];
    cell.textLabel.text = item.name;
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ • %@", item.dylibName, item.enabled ? @"Selected" : @"OFF"];
    cell.detailTextLabel.textColor = item.enabled ? UIColor.systemGreenColor : UIColor.secondaryLabelColor;

    if (item.iconPath.length) cell.imageView.image = [UIImage imageWithContentsOfFile:item.iconPath];
    else cell.imageView.image = nil;

    UISwitch *toggle = [UISwitch new];
    toggle.on = item.enabled;
    toggle.enabled = item.available;
    toggle.tag = indexPath.row;
    [toggle addTarget:self action:@selector(toggleChanged:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = toggle;
    return cell;
}

- (void)toggleChanged:(UISwitch *)sender {
    NSInteger row = sender.tag;
    if (row < 0 || row >= self.filtered.count) return;
    KTHDylibItem *item = self.filtered[row];
    [KiraTweakHub.sharedHub setPendingEnabled:sender.isOn forItem:item];
    [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:row inSection:0]] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    KTHDylibItem *item = self.filtered[indexPath.row];
    NSString *message = [NSString stringWithFormat:@"%@\n\nDetected at:\n%@\n\n%@\n\nChanges apply on next launch.", item.dylibName, item.path ?: @"", item.enabled ? @"Selected" : @"OFF"];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:item.name message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    NSString *q = searchText.lowercaseString;
    if (!q.length) self.filtered = KiraTweakHub.sharedHub.items;
    else self.filtered = [KiraTweakHub.sharedHub.items filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(KTHDylibItem *item, NSDictionary *bindings) {
        return [item.name.lowercaseString containsString:q] || [item.dylibName.lowercaseString containsString:q];
    }]];
    [self.tableView reloadData];
}

@end

__attribute__((constructor)) static void KTHConstructor(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [KiraTweakHub.sharedHub bootstrap];
    });
}
