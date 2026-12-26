<div align="center">

  <img src="./Docs/logo.png" alt="Nuvio" width="160" height="160" />

  # Nuvio Mobile

  Fork no oficial de [Nuvio](https://github.com/NuvioMedia/NuvioMobile), basado en [mbpictures/NuvioMobile](https://github.com/mbpictures/NuvioMobile). Mantiene la aplicación original y corrige la función «Enviar a la TV», sin necesidad de instalar software en el receptor.

  Este fork solo ofrece soporte para iOS.

  [Descargar](https://github.com/pablokbg/NuvioMobile/releases/latest) · [Instalación](#instalación) · [Compilación](#compilación) · [English](#english)

</div>

## Características

- Detección automática de receptores en la red local.
- Botón de envío en la parte superior de la pantalla de inicio y acceso desde el reproductor. Con un receptor conectado, todo lo que se reproduce se envía a la TV.
- Servidor local para receptores DLNA sin soporte HTTPS, activo solo durante el envío y con direcciones aleatorias.
- Conversión de audio Dolby Digital, Dolby Digital Plus y DTS a AAC estéreo en Google Cast, sin recodificar el vídeo.
- Conversión de MKV a HLS en el dispositivo para AirPlay, sin recodificar el vídeo.
- Subtítulos en la TV: los elegidos en el reproductor, tanto los integrados en un MKV como los de un complemento, con su retraso. Se pueden cambiar durante el envío.
- Cambio automático a una fuente de 1080p o inferior cuando el receptor de Google Cast rechaza la original.
- Reanudación desde la última posición de reproducción.
- Control desde la aplicación y desde los controles multimedia del sistema.
- Envío en segundo plano y con el dispositivo bloqueado, con controles en la pantalla de bloqueo aunque se cierre el reproductor.
- Notificación de errores de conexión, formato y reproducción.

## Compatibilidad

| Protocolo | MP4 | MKV | HLS | Subtítulos |
|---|:---:|:---:|:---:|:---:|
| DLNA / UPnP | ✓ | ✓ | – | Experimental |
| Google Cast | ✓ | ✓ | ✓ | Experimental |
| AirPlay | Experimental | Experimental | Experimental | Experimental |

El vídeo se transmite sin recodificar, por lo que el receptor debe admitir su códec y su resolución. En DLNA también debe admitir el códec de audio. Solo se envían subtítulos de texto: no se admiten los de imagen (PGS, VobSub), los integrados en un MP4 ni los de fuentes HLS. «Experimental» indica que la función está implementada, pero pendiente de validación.

> **Estado de la validación.** DLNA y Google Cast se han probado con receptores físicos desde el simulador de iOS. En iPhone se han comprobado el envío por DLNA y Google Cast y los controles en la pantalla de bloqueo. AirPlay se ha probado con un receptor físico desde macOS, con el mismo conversor. Los subtítulos se han enviado por DLNA a un receptor físico, que los ha descargado, y se han reproducido en iOS con el conversor de AirPlay. Queda pendiente AirPlay en iPhone y confirmar los subtítulos en la pantalla del receptor.

### Hoja de ruta

- Validación de audio TrueHD.
- Validación de los subtítulos en Google Cast y AirPlay.

## Instalación

1. Descarga la IPA desde [Releases](https://github.com/pablokbg/NuvioMobile/releases/latest).
2. Fírmala e instálala con [SideStore](https://sidestore.io/) o una herramienta equivalente.
3. Concede el permiso de red local y conecta el iPhone y el receptor a la misma red.

La IPA se distribuye sin firmar y sin claves de servicios externos; las funciones que dependen de ellas, como la cuenta de Nuvio, no están disponibles. En aplicaciones firmadas con una cuenta gratuita de Apple, iOS bloquea la búsqueda DLNA habitual; en ese caso se consulta directamente a cada equipo de la red local.

## Compilación

**Requisitos:** macOS, Xcode 27, Java 17, CocoaPods y `ANDROID_HOME` definido (puede apuntar a un directorio vacío).

```bash
git clone --recurse-submodules https://github.com/pablokbg/NuvioMobile.git
cd NuvioMobile
./scripts/prepare-ios-dependencies.sh
(cd iosApp && pod install)
./scripts/build-ios-ipa.sh
```

| Directorio | Contenido |
|---|---|
| `composeApp/` | Código compartido en Kotlin y Compose Multiplatform |
| `iosApp/iosApp/Cast/` | Implementación de DLNA, Google Cast y AirPlay |
| `iosApp/iosAppTests/` | Pruebas de iOS |

## English

Unofficial fork of [Nuvio](https://github.com/NuvioMedia/NuvioMobile), based on [mbpictures/NuvioMobile](https://github.com/mbpictures/NuvioMobile), with improved TV casting over DLNA/UPnP, Google Cast and AirPlay. Only iOS is supported. See the compatibility table above for supported containers. DLNA and Google Cast have been tested with physical receivers from the iOS simulator; on iPhone, DLNA, Google Cast and the lock screen controls have been checked, while AirPlay is still pending; AirPlay has been tested with a physical receiver from macOS. Unsigned builds are available in [Releases](https://github.com/pablokbg/NuvioMobile/releases/latest).

## Licencia y créditos

Distribuido bajo licencia [GPL-3.0](./LICENSE). Nuvio, su nombre y su logotipo pertenecen a [NuvioMedia](https://github.com/NuvioMedia/NuvioMobile).

Nuvio no aloja ni distribuye contenido. Consulta el [aviso legal](https://nuvioapp.space/legal).
