// Brimsy: alle Player einzeln lesen und einen bestimmten steuern.
// Lizenz wie der Rest dieses Ordners (BSD 3-Clause).
//
// mediaremoted nimmt das Ziel eines Befehls von uns nicht an: er geht immer an
// den vom System gewählten Player. Deshalb wird für die Dauer eines Befehls die
// Wahl des Systems auf den gewünschten Player gesetzt und gleich wieder
// freigegeben (`MRMediaRemoteSetOverriddenNowPlayingApplication`).

#include <dlfcn.h>

#import "MediaRemoteAdapter.h"
#import "adapter/env.h"
#import "adapter/globals.h"
#import "adapter/keys.h"
#import "adapter/now_playing.h"
#import "adapter/players.h"
#import "private/MediaRemote.h"
#import "test/NowPlayingTest.h"
#import "utility/Debounce.h"
#import "utility/helpers.h"

#define TARGET_TIMEOUT_MILLIS 2000
#define GATHER_TIMEOUT_MILLIS 2000
#define COMMAND_SEEK 24

typedef void (*OverrideFunc)(NSString *);
typedef void (*SendToPlayerFunc)(int, NSDictionary *, id, unsigned int,
                                 dispatch_queue_t, void (^)(id));

static void *symbol(const char *name) {
    static void *handle = NULL;
    if (handle == NULL) {
        handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    }
    return handle ? dlsym(handle, name) : NULL;
}

static bool available(void) {
    return g_mediaRemote.getNowPlayingClients && g_mediaRemote.getPlaybackStateForPlayer &&
           g_mediaRemote.getNowPlayingInfoForPlayer && g_mediaRemote.getLocalOrigin &&
           g_mediaRemote.nowPlayingPlayerPathCreate && g_mediaRemote.nowPlayingClientGetBundleIdentifier &&
           g_mediaRemote.nowPlayingClientGetProcessIdentifier &&
           symbol("MRMediaRemoteSetOverriddenNowPlayingApplication") &&
           symbol("MRMediaRemoteSendCommandToPlayer");
}

static id pathFor(id client) {
    return CFBridgingRelease(g_mediaRemote.nowPlayingPlayerPathCreate(g_mediaRemote.getLocalOrigin(), client, nil));
}

#pragma mark Lesen

static bool gathering = false;
static bool changedWhileGathering = false;
// Das zuletzt gemeldete Cover je Prozess samt Lied: es geht nur hinaus, wenn
// sich Bild oder Lied geändert hat.
static NSMutableDictionary<NSNumber *, NSArray *> *sentArtwork = nil;
static NSString *previousLine = nil;

static void gather(void);

static void emit(NSArray *players, int elected) {
    NSString *line = serializeJsonDictionarySafe(@{@"type" : @"players", @"elected" : @(elected), @"players" : players}, false);
    if (line != nil && ![line isEqualToString:previousLine]) {
        previousLine = [line copy];
        printOut(line);
    }
}

static void gather(void) {
    if (gathering) {
        changedWhileGathering = true;
        return;
    }
    gathering = true;
    // Antwortet das System nie, darf die Liste nicht für immer stehen.
    __block bool answered = false;
    __block bool abandoned = false;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, GATHER_TIMEOUT_MILLIS * NSEC_PER_MSEC),
                   g_serialdispatchQueue, ^{
      if (!answered) {
          abandoned = true;
          gathering = false;
          if (changedWhileGathering) {
              changedWhileGathering = false;
              gather();
          }
      }
    });
    g_mediaRemote.getNowPlayingApplicationPID(g_serialdispatchQueue, ^(int elected) {
      g_mediaRemote.getNowPlayingClients(g_serialdispatchQueue, ^(NSArray *clients) {
        if (abandoned) {
            return;
        }
        answered = true;
        NSMutableDictionary<NSNumber *, NSDictionary *> *found = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSNumber *, NSArray *> *artwork = [NSMutableDictionary dictionary];
        dispatch_group_t group = dispatch_group_create();
        for (id client in clients) {
            int pid = g_mediaRemote.nowPlayingClientGetProcessIdentifier(client);
            NSString *bundle = (__bridge NSString *)g_mediaRemote.nowPlayingClientGetBundleIdentifier(client);
            NSString *parent = nil;
            if ([client respondsToSelector:@selector(parentApplicationBundleIdentifier)]) {
                parent = [client performSelector:@selector(parentApplicationBundleIdentifier)];
            }
            if (pid == 0 || bundle == nil || [bundle isEqualToString:@(TEST_CLIENT_BUNDLE_ID)]) {
                continue;
            }
            id path = pathFor(client);
            dispatch_group_enter(group);
            g_mediaRemote.getPlaybackStateForPlayer(path, g_serialdispatchQueue, ^(unsigned int state) {
              g_mediaRemote.getNowPlayingInfoForPlayer(path, true, g_serialdispatchQueue, ^(NSDictionary *info, id image) {
                NSMutableDictionary *entry = convertNowPlayingInformation(info, true, false, true);
                entry[kMRAProcessIdentifier] = @(pid);
                entry[kMRABundleIdentifier] = bundle;
                if (parent != nil) {
                    entry[kMRAParentApplicationBundleIdentifier] = parent;
                }
                entry[kMRAPlaying] = @((BOOL)(state == 1));
                NSData *art = info[kMRMediaRemoteNowPlayingInfoArtworkData];
                if ([art isKindOfClass:[NSData class]] && art.length > 0) {
                    NSArray *stamp = @[ entry[kMRATitle] ?: @"", entry[kMRAArtist] ?: @"", art ];
                    artwork[@(pid)] = stamp;
                    if (![sentArtwork[@(pid)] isEqualToArray:stamp]) {
                        entry[kMRAArtworkData] = art;
                    }
                }
                found[@(pid)] = entry;
                dispatch_group_leave(group);
              });
            });
        }
        __block bool done = false;
        void (^finish)(void) = ^{
          if (done) {
              return;
          }
          done = true;
          NSMutableArray *players = [NSMutableArray array];
          for (NSNumber *pid in [found.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
              [players addObject:found[pid]];
          }
          // Wer gerade kein Cover hat, bekommt das alte nicht noch einmal.
          for (NSNumber *pid in sentArtwork.allKeys) {
              if (found[pid] != nil && artwork[pid] == nil) {
                  artwork[pid] = sentArtwork[pid];
              }
          }
          sentArtwork = artwork;
          emit(players, elected);
          gathering = false;
          if (changedWhileGathering) {
              changedWhileGathering = false;
              gather();
          }
        };
        dispatch_group_notify(group, g_serialdispatchQueue, finish);
        // Ein Player, der nicht antwortet, hält die Liste nicht auf.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, GATHER_TIMEOUT_MILLIS * NSEC_PER_MSEC),
                       g_serialdispatchQueue, finish);
      });
    });
}

void adapterPlayersStart(void) {
    if (!available()) {
        return;
    }
    sentArtwork = [NSMutableDictionary dictionary];
    static Debounce *debounce = nil;
    debounce = [[Debounce alloc] initWithDelay:0.2 queue:g_serialdispatchQueue];
    for (NSString *name in @[
             @"_MRMediaRemotePlayerNowPlayingInfoDidChangeNotification",
             @"_MRMediaRemotePlayerPlaybackStateDidChangeNotification",
             @"_MRMediaRemotePlayerIsPlayingDidChangeNotification",
             @"_MRMediaRemoteNowPlayingPlayerDidRegister",
             @"_MRMediaRemoteNowPlayingPlayerDidUnregister",
             @"_MRMediaRemoteNowPlayingApplicationDidUnregister",
             @"_MRMediaRemoteActivePlayerDidChange",
             @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
         ]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name
                                                        object:nil
                                                         queue:nil
                                                    usingBlock:^(NSNotification *notification) {
                                                      (void)notification;
                                                      dispatch_async(g_serialdispatchQueue, ^{
                                                        [debounce call:^{
                                                          gather();
                                                        }];
                                                      });
                                                    }];
    }
    dispatch_async(g_serialdispatchQueue, ^{
      gather();
    });
}

#pragma mark Steuern

static int electedPID(void) {
    __block int elected = 0;
    dispatch_semaphore_t wait = dispatch_semaphore_create(0);
    g_mediaRemote.getNowPlayingApplicationPID(g_serialdispatchQueue, ^(int pid) {
      elected = pid;
      dispatch_semaphore_signal(wait);
    });
    dispatch_semaphore_wait(wait, dispatch_time(DISPATCH_TIME_NOW, TARGET_TIMEOUT_MILLIS * NSEC_PER_MSEC));
    return elected;
}

// Der Merker liegt von kurz vor dem Überschreiben bis nach dem Freigeben. Stirbt
// der Prozess dazwischen, zeigt er, dass ein Rest von uns geblieben sein kann.
static NSString *markerPath(void) {
    NSString *path = NSProcessInfo.processInfo.environment[@"MEDIAREMOTEADAPTER_MARKER"];
    return path.length > 0 ? path : nil;
}

static bool markerExists(void) {
    return markerPath() != nil && [NSFileManager.defaultManager fileExistsAtPath:markerPath()];
}

static void setMarker(void) {
    [NSData.data writeToFile:markerPath() atomically:NO];
}

static void removeMarker(void) {
    if (markerPath() != nil) {
        [NSFileManager.defaultManager removeItemAtPath:markerPath() error:nil];
    }
}

// Die angemeldeten Player; `nil`, wenn das System nicht antwortet.
static NSArray *nowPlayingClients(void) {
    __block NSArray *found = nil;
    dispatch_semaphore_t wait = dispatch_semaphore_create(0);
    g_mediaRemote.getNowPlayingClients(g_serialdispatchQueue, ^(NSArray *clients) {
      found = clients ?: @[];
      dispatch_semaphore_signal(wait);
    });
    dispatch_semaphore_wait(wait, dispatch_time(DISPATCH_TIME_NOW, TARGET_TIMEOUT_MILLIS * NSEC_PER_MSEC));
    return found;
}

static id clientWithPID(NSArray *clients, int pid) {
    for (id one in clients) {
        if (g_mediaRemote.nowPlayingClientGetProcessIdentifier(one) == pid) {
            return one;
        }
    }
    return nil;
}

static void overrideWith(id client) {
    OverrideFunc override = (OverrideFunc)symbol("MRMediaRemoteSetOverriddenNowPlayingApplication");
    override((__bridge NSString *)g_mediaRemote.nowPlayingClientGetBundleIdentifier(client));
}

static void release_(void) {
    OverrideFunc override = (OverrideFunc)symbol("MRMediaRemoteSetOverriddenNowPlayingApplication");
    override(nil);
    waitForCommandCompletion();
    removeMarker();
}

// Einen Befehl an den Player mit dieser Prozessnummer. Ist er inzwischen weg,
// geschieht nichts; lässt er sich nicht zur Wahl machen, wird nichts gesendet.
static void target(int pid, int command, NSDictionary *options) {
    if (!available()) {
        fail(@"Player control is not available on this system");
    }
    id client = clientWithPID(nowPlayingClients(), pid);
    if (client == nil) {
        return;
    }
    SendToPlayerFunc send = (SendToPlayerFunc)symbol("MRMediaRemoteSendCommandToPlayer");
    // Liegt noch ein Rest von uns, wird er auch beim gewählten Player gelöst.
    bool overridden = electedPID() != pid || markerExists();
    if (overridden) {
        if (markerPath() != nil) {
            setMarker();
        }
        overrideWith(client);
        // mediaremoted übernimmt die Wahl nicht sofort: kurz nachfragen.
        int tries = 0;
        while (electedPID() != pid && ++tries < 40) {
            usleep(25000);
        }
        if (tries >= 40) {
            release_();
            // Hat er sich inzwischen abgemeldet, ist das kein Fehlschlag.
            NSArray *clients = nowPlayingClients();
            if (clients != nil && clientWithPID(clients, pid) == nil) {
                return;
            }
            failf(@"Could not make process %d the now playing application", pid);
        }
    }
    dispatch_semaphore_t sent = dispatch_semaphore_create(0);
    send(command, options, pathFor(client), 0, g_serialdispatchQueue, ^(id result) {
      (void)result;
      dispatch_semaphore_signal(sent);
    });
    dispatch_semaphore_wait(sent, dispatch_time(DISPATCH_TIME_NOW, TARGET_TIMEOUT_MILLIS * NSEC_PER_MSEC));
    if (overridden) {
        release_();
    } else {
        waitForCommandCompletion();
    }
}

// Einen Rest lösen. `nil` allein wirkt aus einem neuen Prozess nicht, erst nach
// eigenem Setzen. Gesetzt wird der gerade gewählte Player: das ändert nichts an
// der Wahl und startet nichts. Ohne Player ist auch nichts überschrieben.
extern void adapter_release() {
    if (!markerExists() || !available()) {
        return;
    }
    NSArray *clients = nowPlayingClients();
    if (clients == nil) {
        return;
    }
    id client = clientWithPID(clients, electedPID()) ?: clients.firstObject;
    if (client == nil) {
        removeMarker();
        return;
    }
    overrideWith(client);
    waitForCommandCompletion();
    release_();
}

extern void adapter_target_env() {
    int pid = getEnvFuncParamIntSafe(@"adapter_target", 0, @"pid");
    NSString *verb = getEnvFuncParamSafe(@"adapter_target", 1, @"verb");
    long value = getEnvFuncParamLongSafe(@"adapter_target", 2, @"value");
    if ([verb isEqualToString:@"send"]) {
        target(pid, (int)value, nil);
    } else if ([verb isEqualToString:@"seek"] && value >= 0) {
        target(pid, COMMAND_SEEK, @{@"kMRMediaRemoteOptionPlaybackPosition" : @(value / 1000000.0)});
    } else {
        failf(@"Invalid target command: %@", verb);
    }
}
