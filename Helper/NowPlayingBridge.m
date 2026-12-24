// NowPlayingBridge — puente a MediaRemote para saber qué suena en el Mac.
//
// Por qué existe: desde macOS 15.4 MediaRemote solo responde a procesos con un
// entitlement de Apple; una app firmada ad-hoc recibe `nil`. `/usr/bin/perl` sí
// está en la lista blanca (bundle id com.apple.perl), así que la app lanza perl,
// perl carga esta dylib con DynaLoader y llama a `muesca_run`. Desde ahí todo lo
// que hacemos con MediaRemote se ejecuta "como perl" y funciona.
// Verificado en macOS 27.2 (2026-11-25): devuelve título de Spotify y de vídeos del
// navegador; desde un binario propio devuelve nil.
//
// Protocolo (una línea JSON por evento en stdout):
//   {"type":"np","title":..,"artist":..,"album":..,"duration":..,"elapsed":..,
//    "timestamp":<epoch>,"rate":..,"playing":bool,"bundle":..,"artworkId":..,
//    "artwork":<base64 opcional, solo cuando cambia>}
// Órdenes por stdin, una por línea: play, pause, toggle, next, prev, seek <seg>.
// Si stdin se cierra (la app murió) el proceso sale: nunca queda un perl huérfano.

#import <Foundation/Foundation.h>
#import <dlfcn.h>

typedef void (*MRGetInfo)(dispatch_queue_t, void (^)(CFDictionaryRef));
typedef void (*MRGetIsPlaying)(dispatch_queue_t, void (^)(Boolean));
typedef void (*MRGetClient)(dispatch_queue_t, void (^)(id));
typedef CFStringRef (*MRClientBundle)(id);
typedef void (*MRRegister)(dispatch_queue_t);
typedef Boolean (*MRSendCommand)(int, CFDictionaryRef);
typedef void (*MRSetElapsed)(double);

static MRGetInfo gGetInfo;
static MRGetIsPlaying gIsPlaying;
static MRGetClient gGetClient;
static MRClientBundle gClientBundle;
static MRClientBundle gClientParentBundle;
static MRSendCommand gSend;
static MRSetElapsed gSetElapsed;
static NSString *gLastArtworkId = nil;
static BOOL gPending = NO;

static void emit(NSDictionary *d) {
    NSData *json = [NSJSONSerialization dataWithJSONObject:d options:0 error:nil];
    if (!json) return;
    fwrite(json.bytes, 1, json.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

static id clean(id v) {
    if (!v) return [NSNull null];
    if ([v isKindOfClass:[NSString class]] || [v isKindOfClass:[NSNumber class]]) return v;
    if ([v isKindOfClass:[NSDate class]]) return @([(NSDate *)v timeIntervalSince1970]);
    return [v description];
}

static void refresh(void) {
    gGetInfo(dispatch_get_main_queue(), ^(CFDictionaryRef ref) {
        NSDictionary *info = (__bridge NSDictionary *)ref;
        gIsPlaying(dispatch_get_main_queue(), ^(Boolean playing) {
            void (^finish)(NSString *) = ^(NSString *bundle) {
                NSMutableDictionary *o = [NSMutableDictionary dictionary];
                o[@"type"] = @"np";
                o[@"playing"] = @(playing ? YES : NO);
                o[@"bundle"] = bundle ?: (id)[NSNull null];
                if (info) {
                    o[@"title"] = clean(info[@"kMRMediaRemoteNowPlayingInfoTitle"]);
                    o[@"artist"] = clean(info[@"kMRMediaRemoteNowPlayingInfoArtist"]);
                    o[@"album"] = clean(info[@"kMRMediaRemoteNowPlayingInfoAlbum"]);
                    o[@"duration"] = clean(info[@"kMRMediaRemoteNowPlayingInfoDuration"]);
                    o[@"elapsed"] = clean(info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"]);
                    o[@"timestamp"] = clean(info[@"kMRMediaRemoteNowPlayingInfoTimestamp"]);
                    o[@"rate"] = clean(info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"]);
                    NSData *art = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
                    id artId = info[@"kMRMediaRemoteNowPlayingInfoArtworkIdentifier"];
                    NSString *aid = artId ? [artId description]
                                          : (art ? [NSString stringWithFormat:@"%lu-%lu", (unsigned long)art.length, (unsigned long)art.hash] : nil);
                    o[@"artworkId"] = aid ?: (id)[NSNull null];
                    // La carátula pesa (50-500 KB): solo viaja cuando cambia.
                    if (art && aid && ![aid isEqualToString:gLastArtworkId]) {
                        o[@"artwork"] = [art base64EncodedStringWithOptions:0];
                        gLastArtworkId = aid;
                    }
                    if (!art) gLastArtworkId = nil;
                }
                emit(o);
            };
            if (gGetClient && gClientBundle) {
                gGetClient(dispatch_get_main_queue(), ^(id client) {
                    NSString *b = nil;
                    if (client) {
                        if (gClientParentBundle) b = (__bridge NSString *)gClientParentBundle(client);
                        if (!b.length) b = (__bridge NSString *)gClientBundle(client);
                    }
                    finish(b);
                });
            } else {
                finish(nil);
            }
        });
    });
}

// Los avisos de MediaRemote llegan en ráfagas (5-10 por cambio de canción):
// agrupamos en 120 ms para mandar un solo evento.
static void scheduleRefresh(void) {
    if (gPending) return;
    gPending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        gPending = NO;
        refresh();
    });
}

static void handleCommand(NSString *line) {
    NSString *l = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    // Códigos de MRMediaRemoteCommand: 0 play, 1 pause, 2 toggle, 4 next, 5 previous.
    if ([l isEqualToString:@"play"]) gSend(0, NULL);
    else if ([l isEqualToString:@"pause"]) gSend(1, NULL);
    else if ([l isEqualToString:@"toggle"]) gSend(2, NULL);
    else if ([l isEqualToString:@"next"]) gSend(4, NULL);
    else if ([l isEqualToString:@"prev"]) gSend(5, NULL);
    else if ([l hasPrefix:@"seek "] && gSetElapsed) gSetElapsed([[l substringFromIndex:5] doubleValue]);
    else if ([l isEqualToString:@"refresh"]) {
        gLastArtworkId = nil; // fuerza reenviar la carátula
    }
    scheduleRefresh();
}

int muesca_run(void) {
    void *h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    if (!h) { emit(@{@"type": @"error", @"message": @"MediaRemote no disponible"}); return 1; }
    gGetInfo = (MRGetInfo)dlsym(h, "MRMediaRemoteGetNowPlayingInfo");
    gIsPlaying = (MRGetIsPlaying)dlsym(h, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    gGetClient = (MRGetClient)dlsym(h, "MRMediaRemoteGetNowPlayingClient");
    gClientBundle = (MRClientBundle)dlsym(h, "MRNowPlayingClientGetBundleIdentifier");
    gClientParentBundle = (MRClientBundle)dlsym(h, "MRNowPlayingClientGetParentAppBundleIdentifier");
    gSend = (MRSendCommand)dlsym(h, "MRMediaRemoteSendCommand");
    gSetElapsed = (MRSetElapsed)dlsym(h, "MRMediaRemoteSetElapsedTime");
    MRRegister reg = (MRRegister)dlsym(h, "MRMediaRemoteRegisterForNowPlayingNotifications");
    if (!gGetInfo || !gIsPlaying || !gSend || !reg) {
        emit(@{@"type": @"error", @"message": @"Símbolos de MediaRemote ausentes"});
        return 1;
    }
    reg(dispatch_get_main_queue());

    NSArray *names = @[
        @"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
        @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
        @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
        @"kMRMediaRemoteNowPlayingApplicationClientStateDidChange",
        @"kMRMediaRemoteNowPlayingPlaybackQueueChangedNotification",
    ];
    for (NSString *n in names) {
        [[NSNotificationCenter defaultCenter] addObserverForName:n object:nil queue:nil usingBlock:^(NSNotification *note) {
            scheduleRefresh();
        }];
    }

    // stdin en un hilo aparte: fgets bloquea.
    [NSThread detachNewThreadWithBlock:^{
        char buf[512];
        while (fgets(buf, sizeof buf, stdin)) {
            NSString *line = [NSString stringWithUTF8String:buf];
            if (line) dispatch_async(dispatch_get_main_queue(), ^{ handleCommand(line); });
        }
        exit(0); // la app se cerró
    }];

    emit(@{@"type": @"ready"});
    refresh();
    // Red de seguridad: algunos reproductores (webs) no avisan al cambiar la posición.
    [NSTimer scheduledTimerWithTimeInterval:15 repeats:YES block:^(NSTimer *t) { scheduleRefresh(); }];
    CFRunLoopRun();
    return 0;
}
