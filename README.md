<div align="center">

  <img src="./Docs/logo.png" alt="Nuvio" width="160" height="160" />

  # Nuvio Mobile

  Reproductor multimedia para iOS con envío a la TV.

  [Descargar](https://github.com/pablokbg/NuvioMobile/releases/latest) · [Instalación](#instalación) · [Compilación](#compilación) · [English](#english)

</div>

## Descripción

Fork no oficial de [Nuvio](https://github.com/NuvioMedia/NuvioMobile), basado en [mbpictures/NuvioMobile](https://github.com/mbpictures/NuvioMobile). Mantiene la aplicación original y corrige la función «Enviar a la TV», sin necesidad de instalar software en el receptor.

Este fork solo ofrece soporte para iOS.

## Características

- Detección automática de receptores en la red local.
- Servidor local para receptores DLNA sin soporte HTTPS, activo solo durante el envío y con direcciones aleatorias.
- Reanudación desde la última posición de reproducción.
- Control desde la aplicación y desde los controles multimedia del sistema.
- Envío en segundo plano y con el dispositivo bloqueado.
- Notificación de errores de conexión, formato y reproducción.

## Compatibilidad

| Protocolo | MP4 | MKV | HLS |
|---|:---:|:---:|:---:|
| DLNA / UPnP | ✓ | ✓ | – |
| Google Cast | Experimental | ✓ | Experimental |
| AirPlay | Experimental | – | Experimental |

El contenido se transmite sin recodificar, por lo que el receptor debe admitir los códecs de vídeo y audio originales. «Experimental» indica que la función está implementada, pero pendiente de validación.

> **Versión preliminar.** Validada en el simulador de iOS con receptores físicos. La validación en iPhone está pendiente.

### Hoja de ruta

- MKV mediante AirPlay.
- Conversión de audio DTS y TrueHD.
- Subtítulos en el receptor.

## Instalación

1. Descarga la IPA desde [Releases](https://github.com/pablokbg/NuvioMobile/releases/latest).
2. Fírmala e instálala con [SideStore](https://sidestore.io/) o una herramienta equivalente.
3. Concede el permiso de red local y conecta el iPhone y el receptor a la misma red.

La IPA se distribuye sin firmar y sin claves de servicios externos; las funciones que dependen de ellas, como la cuenta de Nuvio, no están disponibles. iOS puede restringir la detección DLNA en aplicaciones firmadas con una cuenta gratuita de Apple.

## Compilación

**Requisitos:** macOS, Xcode 27, Java 17, CocoaPods y `ANDROID_HOME` definido (puede apuntar a un directorio vacío).

```bash
git clone --recurse-submodules -b feature/tv-casting https://github.com/pablokbg/NuvioMobile.git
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

Unofficial fork of [Nuvio](https://github.com/NuvioMedia/NuvioMobile), based on [mbpictures/NuvioMobile](https://github.com/mbpictures/NuvioMobile), with improved TV casting over DLNA/UPnP, Google Cast and AirPlay. Only iOS is supported. See the compatibility table above for supported containers. This is a preliminary version: validation on a physical iPhone is pending. Unsigned builds are available in [Releases](https://github.com/pablokbg/NuvioMobile/releases/latest).

## Licencia y créditos

Distribuido bajo licencia [GPL-3.0](./LICENSE). Nuvio, su nombre y su logotipo pertenecen a [NuvioMedia](https://github.com/NuvioMedia/NuvioMobile).

Nuvio no aloja ni distribuye contenido. Consulta el [aviso legal](https://nuvioapp.space/legal).
