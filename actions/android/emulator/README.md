# android/emulator

Starts Android emulators in Docker containers next to the runner (Docker socket of the host, KVM required).
Inputs and outputs: see `action.yml`.

## Architecture

```
job (runner container) --docker socket--> host Docker --> emulator containers (adb :5555, same network as the runner)
                                              |
                      image: budtmo/docker-android:emulator_14.0   (android-api 34, default)
                         or  android-emulator:api<api>            (built from docker/Dockerfile, shared with docker compose)
                         or  android-emulator:api<api>-<type>     (the same with another `image-type` than google_apis)
                                              |
                      snapshot (optional): pmeig-emulator-warm:<hash of image id, device, args>
```

## Android version: `android-api`

| `android-api` | Android | Image |
|---|---|---|
| `34` (default) | 14 | `image` as it is |
| `33`, `35` | 13, 15 | `android-emulator:api<api>`, built from `docker/Dockerfile` |
| `36` (`36.1`: unstable, see below) | 16 | `android-emulator:api<api>`, built from `docker/Dockerfile` |

Above 34 the image is built once per Docker host and per API level: a Docker network is the lock, parallel jobs wait
(`image-timeout`) then reuse it. The log says `image <tag>: built` (once) or `image <tag>: reused`; likewise
`snapshot <tag>: built|reused`. The image carries the label `dockerfile.hash` (hash of `docker/Dockerfile`): it is rebuilt
only when the label differs. An image without label (built by hand with `docker compose build android-emulator` in
the docker project of the host, which holds a **byte-identical copy** of the Dockerfile) is reused as it is: after a change
of the Dockerfile, rebuild it by hand or remove it. Its Dockerfile pins the base by digest, installs
`system-images;android-<api>;google_apis;x86_64`, adds the version to the API table of budtmo's launcher and gives the
data partition 4 GB (550 MB is full on Android 16). Android 16 needs more memory than 2048 MB (the system server
restarted): pass `emulator-args: '-memory 3072 -no-audio -no-boot-anim'`.
The snapshot hash includes the id of the image: each API (and each rebuild) keeps its own snapshot.
Use `36` (Android 16): the system image 36.1 (rev 4) crashes `surfaceflinger` every ~45 s on the emulator of this host (assert `hasReadColorBufferDma` in RegionSampling, with `-gpu host`, swiftshader or guest alike), `36` is stable. Android 16 draws edge to edge: a flow that taps a button at the bottom of a page must `scroll` first.
Adapted from https://github.com/Hashim-K/android-agent-lab (MIT).

```yaml
- uses: pmeig/github-actions/actions/android/emulator@main
  with:
    android-api: '36'
    emulator-args: '-memory 3072 -no-audio -no-boot-anim'
    snapshot: 'true'
```

## System image: `image-type`

`system-images;android-<api>;<image-type>;x86_64`, installed by `docker/Dockerfile` (build argument `ANDROID_IMAGE_TYPE`)
and given to budtmo's launcher (`EMULATOR_IMG_TYPE`), so not with `android-api: '34'` (budtmo's image as it is).
Another kind than `google_apis` is another image, `android-emulator:api<api>-<image-type>`, with its own lock and its own
snapshot; `google_apis` keeps the tag `android-emulator:api<api>`.

| `image-type` | What it is | Download, API 36 |
|---|---|---|
| `google_apis` (default) | AOSP with the Google Play services and Google apps | 1.9 GB |
| `default` | plain AOSP (`sdk_phone64_x86_64`): no Google app or service | 0.85 GB |
| `aosp_atd`, `google_atd` | Automated Test Device (`sdk_slim_x86_64`, `sdk_gslim_x86_64`), made for instrumented tests | 0.75 GB, 0.86 GB |

Contents read in the images of API 36 (`default` rev 2, `aosp_atd` and `google_atd` rev 1):

- `default` has what `google_apis` has less the Google layer: Settings, the system file picker (DocumentsUI), System UI,
  the launcher, the permission dialogs, the WebView, a keyboard. An app that does not call the Google Play services
  runs its flows on it.
- `aosp_atd` has **no Settings app, no DocumentsUI, no System UI and no launcher** (a `FakeSystemApp` stands in), and
  its `build.prop` sets `debug.hwui.drawing_enabled=0`: nothing is drawn, the screenshots are black. A flow that opens
  the settings of the app, picks or saves a file with the system picker, or keeps screenshots fails on it.
- `google_atd` is the same with the Google Play services and Google's file picker (DocumentsUIGoogle): still no
  Settings app, no System UI, nothing drawn.
- API 36.1 only exists as `google_apis`.

The launcher of budtmo waits for a focused window named `...LauncherActivity` before it writes `READY` in
`device_status`: the launcher of `default` (Launcher3) is not named so and the ATD images have none, so `device_status`
may never say `READY` with them. This action does not read it to know that Android booted (adb does), only to print a
diagnostic.

Not run yet on a Docker host with another kind than `google_apis`: the first run tells whether Android 16 still needs
`-memory 3072` without the Google Play services.

```yaml
- uses: pmeig/github-actions/actions/android/emulator@main
  with:
    android-api: '36'
    image-type: 'default'
```

## Through `actions/android/e2e`

`actions/android/e2e` forwards `android-api`, `image-type`, `screen`, `emulator-args`, `memory-per-emulator` and
`cpus-per-emulator` to this action. `emulator-args` replaces its default: keep what you need of
`-memory 2048 -no-audio -no-boot-anim` (e.g. `-memory 2048 -no-audio -no-boot-anim -vsync-rate 30` for a 30 Hz
display). `memory-per-emulator` and `cpus-per-emulator` only decide how many emulators are started; the RAM and the
cores of the guest are `-memory` and `-cores` in `emulator-args`.

## Screen: `screen`

`screen: '<width>x<height>@<dpi>'` runs `wm size` and `wm density` on each emulator once it is up. The emulator keeps
the screen of `device` (`Samsung Galaxy S10`: 1440x3040 at 550 dpi) and Android scales what it drew: the apps draw
fewer pixels, the layout is the same when the density follows the size (`720x1520@275` is the same 419x884 dp with a
quarter of the pixels). It is applied after the boot, so it is not part of the snapshot.
