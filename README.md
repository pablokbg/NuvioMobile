<div align="center">

  <img src="./Docs/logo.png" alt="Nuvio" width="160" height="160" />

  # Nuvio Mobile

  Fork no oficial de [Nuvio](https://github.com/NuvioMedia/NuvioMobile), basado en [mbpictures/NuvioMobile](https://github.com/mbpictures/NuvioMobile). Mantiene la aplicación original y corrige la función «Enviar a la TV», sin necesidad de instalar software en el receptor.

  Este fork solo ofrece soporte para iOS.

  **Proyecto en fase beta.** Las funciones se prueban a medida que se desarrollan, por lo que puede haber errores y cambios entre versiones.

  [Descargar](https://github.com/pablokbg/NuvioMobile/releases/latest) · [Instalación](#instalación) · [Compilación](#compilación) · [English](#english)

</div>

## Envío a la TV

<table align="center">
  <tr>
    <td align="center" width="33%"><img src="./Docs/screenshots/inicio.png" alt="Pantalla de inicio con el botón de envío" /></td>
    <td align="center" width="33%"><img src="./Docs/screenshots/receptores.png" alt="Lista de receptores por AirPlay, DLNA y Google Cast" /></td>
    <td align="center" width="33%"><img src="./Docs/screenshots/barra.png" alt="Barra de reproducción en Inicio durante el envío" /></td>
  </tr>
  <tr>
    <td align="center"><b>Botón de envío</b><br />Disponible en la pantalla de inicio</td>
    <td align="center"><b>Receptores</b><br />AirPlay, DLNA y Google Cast en una misma lista</td>
    <td align="center"><b>Durante el envío</b><br />Progreso, pausa y vuelta al reproductor</td>
  </tr>
</table>

<table align="center">
  <tr>
    <td align="center" width="50%"><img src="./Docs/screenshots/reproductor.png" alt="Controles del reproductor durante el envío" /></td>
    <td align="center" width="50%"><img src="./Docs/screenshots/subtitulos.png" alt="Selección de subtítulos y colores durante el envío" /></td>
  </tr>
  <tr>
    <td align="center"><b>Control desde el iPhone</b><br />Pausa, avance, audio y fuentes</td>
    <td align="center"><b>Subtítulos</b><br />Idioma, tamaño y colores sin salir del reproductor</td>
  </tr>
</table>

## Iconos de la aplicación

El icono se cambia en **Perfil → Apariencia → Icono de la app**. A los colores de la aplicación original se suma una sección de iconos temáticos:

<table align="center">
  <tr>
    <td align="center"><img src="./Docs/icons/batman.png" alt="Icono Batman" width="96" height="96" /><br />Batman</td>
    <td align="center"><img src="./Docs/icons/superman.png" alt="Icono Superman" width="96" height="96" /><br />Superman</td>
    <td align="center"><img src="./Docs/icons/hulk.png" alt="Icono Hulk" width="96" height="96" /><br />Hulk</td>
    <td align="center"><img src="./Docs/icons/dune.png" alt="Icono Dune" width="96" height="96" /><br />Dune</td>
  </tr>
</table>

<table align="center">
  <tr>
    <td align="center"><img src="./Docs/icons/harry-potter.png" alt="Icono Harry Potter" width="96" height="96" /><br />Harry Potter</td>
    <td align="center"><img src="./Docs/icons/star-wars.png" alt="Icono Star Wars" width="96" height="96" /><br />Star Wars</td>
    <td align="center"><img src="./Docs/icons/lord-of-the-rings.png" alt="Icono El Señor de los Anillos" width="96" height="96" /><br />El Señor de los Anillos</td>
  </tr>
</table>

## Características

- Detección automática de receptores en la red local.
- Botón de envío en la parte superior de la pantalla de inicio y acceso desde el reproductor. Con un receptor conectado, todo lo que se reproduce se envía a la TV.
- Servidor local para receptores DLNA sin soporte HTTPS, activo solo durante el envío y con direcciones aleatorias.
- Conversión de audio Dolby Digital, Dolby Digital Plus y DTS a AAC estéreo en Google Cast, sin recodificar el vídeo.
- Conversión de MKV a HLS en el dispositivo para AirPlay, sin recodificar el vídeo.
- Subtítulos en la TV: los elegidos en el reproductor, tanto los integrados en un MKV como los de un complemento, con su retraso. Se pueden cambiar durante el envío.
- Estilo de los subtítulos en la TV: tamaño, color, fondo, opacidad y negrita. Los cambios hechos en el reproductor o en Ajustes se aplican durante el envío.
- Barra de reproducción en la pantalla de inicio durante el envío, con pausa y acceso directo al reproductor.
- Envío de fuentes 4K a los receptores que las admiten.
- Cambio automático a otra fuente de 1080p o inferior, sin perder la posición, cuando el receptor rechaza la original o la red no alcanza la velocidad que necesita.
- Cambio de la pista de audio de un MKV durante el envío por Google Cast y AirPlay.
- Reanudación desde la última posición de reproducción y cambio de protocolo sin perderla.
- Control desde la aplicación y desde los controles multimedia del sistema.
- Envío en segundo plano y con el dispositivo bloqueado, con controles en la pantalla de bloqueo aunque se cierre el reproductor.
- Recuperación automática del envío en el mismo minuto si se interrumpe la conexión con el receptor durante menos de tres minutos.
- Notificación de errores de conexión, formato y reproducción.
- Selector de icono con secciones de colores y temáticas.

## Compatibilidad

| Protocolo | MP4 | MKV | HLS | Subtítulos |
|---|:---:|:---:|:---:|:---:|
| DLNA / UPnP | ✓ | ✓ | – | ✓ |
| Google Cast | ✓ | ✓ | ✓ | ✓ |
| AirPlay | Experimental | ✓ | Experimental | ✓ |

El vídeo se transmite sin recodificar, por lo que el receptor debe admitir su códec y su resolución. En DLNA también debe admitir el códec de audio. Las fuentes 4K de mayor tamaño pueden necesitar unos 100 Mbps sostenidos en la red local. Solo se envían subtítulos de texto: no se admiten los de imagen (PGS, VobSub), los integrados en un MP4 ni los de fuentes HLS. El estilo se envía con los mecanismos estándar de cada protocolo, por lo que su aspecto final depende del receptor. En DLNA los dibuja la propia TV y algunas ignoran el color y el tamaño; si la TV también ofrece Google Cast o AirPlay, son preferibles para conservar el estilo. La tipografía, la sombra y el redondeo del fondo no se envían. En DLNA, cambiar los subtítulos o su estilo recarga el vídeo en la misma posición. En Google Cast se cambian sin interrumpir la reproducción; tras once cambios en un mismo envío, el siguiente recarga el vídeo. «Experimental» indica que la función está implementada, pero pendiente de validación.

> **Estado de la validación.** En iPhone se han comprobado, con receptores físicos, el envío por DLNA, Google Cast y AirPlay, los subtítulos por los tres protocolos y los controles en la pantalla de bloqueo. El cambio de color de los subtítulos se ha comprobado en pantalla por Google Cast y AirPlay. También en iPhone, por Google Cast, se han comprobado el cambio de subtítulos sin recargar el vídeo, el cambio automático de fuente cuando la TV no admite 4K y el envío con el dispositivo bloqueado durante periodos cortos. En envíos largos con el dispositivo bloqueado, el vídeo podía detenerse a los pocos minutos; la corrección se ha comprobado en el simulador y está pendiente de confirmar en un iPhone. Desde el simulador de iOS se han comprobado la reproducción en 4K por Google Cast y DLNA, el cambio de audio por Google Cast y el paso de DLNA a Google Cast.

### Hoja de ruta

- Validación de audio TrueHD.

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

Unofficial fork of [Nuvio](https://github.com/NuvioMedia/NuvioMobile), based on [mbpictures/NuvioMobile](https://github.com/mbpictures/NuvioMobile), with improved TV casting over DLNA/UPnP, Google Cast and AirPlay. Only iOS is supported. The project is in beta: features are tested as they are developed. See the compatibility table above for supported containers. Casting and subtitles over the three protocols have been checked on iPhone with physical receivers. Subtitle style follows the app settings while casting; some DLNA receivers ignore colour and size. Unsigned builds are available in [Releases](https://github.com/pablokbg/NuvioMobile/releases/latest).

## Licencia y créditos

Distribuido bajo licencia [GPL-3.0](./LICENSE). Nuvio, su nombre y su logotipo pertenecen a [NuvioMedia](https://github.com/NuvioMedia/NuvioMobile).

Las capturas se han realizado en el simulador de iOS con un receptor de demostración. Muestran material adaptado de *Sintel*, *Tears of Steel* y *Big Buck Bunny* ([CC BY 3.0](https://creativecommons.org/licenses/by/3.0/)) y de *Spring*, *Cosmos Laundromat* y *Charge* ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)), © Blender Foundation / Blender Studio.

Los iconos temáticos son diseños no oficiales inspirados en los colores de cada título. Los nombres mencionados son marcas de sus respectivos propietarios, sin relación con este proyecto.

Nuvio no aloja ni distribuye contenido. Consulta el [aviso legal](https://nuvioapp.space/legal).
