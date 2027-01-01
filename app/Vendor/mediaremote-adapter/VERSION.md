# mediaremote-adapter (fest eingebunden)

- Quelle: https://github.com/ungive/mediaremote-adapter
- Version: v0.9.1, Commit ca788dc4375c50433e64c7891a8002eda2018a3d
- Lizenz: BSD-3-Clause (`LICENSE`, kommt als `mediaremote-adapter-LICENSE.txt` in die App)
- Übernommen: `src/` (aus `src/test` nur NowPlayingTest), `include/`, `bin/mediaremote-adapter.pl`; geändert sind `src/adapter/stream.m` (beendet sich mit der App; `--players`)
  und `bin/mediaremote-adapter.pl` (Option `--players`, Funktionen `target` und `release`). Neu von Brimsy: `src/adapter/players.m` und `.h`
  (Liste aller Player auf Meldungen hin; Befehl an einen Player, indem für die Dauer des Befehls
  `MRMediaRemoteSetOverriddenNowPlayingApplication` gesetzt wird, denn ein Ziel im Befehl selbst verwirft `mediaremoted`; der Merker `MEDIAREMOTEADAPTER_MARKER` hält fest, dass noch nicht freigegeben ist).
  Gebaut wird ohne `adapter/test.m` (`build-adapter.sh`), mit clang statt CMake.
