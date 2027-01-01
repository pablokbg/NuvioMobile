<div align="center">

  <img src="./Docs/logo.png" alt="Nuvio" width="160" height="160" />

  # Nuvio Mobile

  Fork no oficial de [Nuvio](https://github.com/NuvioMedia/NuvioMobile), basado en [mbpictures/NuvioMobile](https://github.com/mbpictures/NuvioMobile). Mantiene la aplicación original y corrige la función «Enviar a la TV», sin necesidad de instalar software en el receptor.

  Este fork es exclusivo para iOS: no incluye el código de Android ni el de escritorio del proyecto original.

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

<p align="center">
  <img src="./Docs/screenshots/iconos.png" alt="Iconos temáticos: Batman, Superman, Hulk, Dune, Harry Potter, Star Wars y El Señor de los Anillos" width="800" />
</p>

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
- Cambio automático de fuente, sin perder la posición, cuando el receptor rechaza un vídeo 4K, lo reinicia varias veces o la red no alcanza la velocidad que necesita: primero otra 4K más ligera y después una de 1080p.
- Paso automático de Google Cast a DLNA, en la misma TV y en el mismo minuto, cuando el receptor no puede con un vídeo y no queda otra fuente.
- Cambio de la pista de audio de un MKV durante el envío por Google Cast y AirPlay.
- Reanudación desde la última posición de reproducción y cambio de protocolo sin perderla.
- Control desde la aplicación y desde los controles multimedia del sistema.
- Envío en segundo plano y con el dispositivo bloqueado, con controles en la pantalla de bloqueo aunque se cierre el reproductor.
- Recuperación automática del envío en el mismo minuto si se interrumpe la conexión con el receptor durante menos de tres minutos.
- Notificación de errores de conexión, formato y reproducción.
- Registro local de los cortes, sin enlaces ni títulos, que se puede compartir desde los ajustes avanzados.
- Selector de icono con secciones de colores y temáticas.

## Compatibilidad

| | DLNA | Google Cast | AirPlay |
|---|:---:|:---:|:---:|
| **MP4** | ✓ | ✓ | Beta |
| **MKV** | ✓ | ✓ | ✓ |
| **HLS** | ✗ | ✓ | Beta |
| **Subs** | ✓ | ✓ | ✓ |

- ✓ Funciona.
- **Beta:** está incluido, pero falta probarlo con un iPhone.
- ✗ No funciona.

**Qué tener en cuenta**

- **Vídeo:** no se recodifica; la TV debe admitir el códec y la resolución.
- **Audio:** si la TV no admite el formato, como DTS o TrueHD, se convierte a AAC.
- **4K:** los archivos más grandes pueden necesitar unos 100 Mbps en la red local.
- **Subtítulos:** solo de texto. No se envían los PGS o VobSub, los integrados en MP4 ni los de HLS.
- **Color y tamaño de los subtítulos:** Google Cast y AirPlay los respetan; por DLNA depende de la TV.

<details>
<summary><b>Estado de las pruebas</b></summary>

- **En iPhone, con TV físicas:** envío y subtítulos por los tres protocolos, controles en la pantalla de bloqueo y, por Google Cast, una hora seguida de envío, más de 20 minutos con el dispositivo bloqueado y cambio automático de fuente si la TV no admite 4K.
- **En el simulador, con TV físicas:** 4K por Google Cast y DLNA, cambio de audio por Google Cast, paso de un protocolo a otro, saltos en películas pesadas y, con el dispositivo bloqueado, recuperación por Google Cast y DLNA tras un minuto sin red, tanto si falla en la TV como en el iPhone.
- **Pendiente de confirmar en iPhone:** envíos largos por AirPlay y DLNA, envío durante una llamada, audio convertido por DLNA, recuperación por AirPlay y paso a una fuente 4K más ligera (probado por DLNA con un receptor simulado).
- **Limitación conocida:** cambiar los subtítulos recarga el vídeo en la misma posición por DLNA; por Google Cast, solo tras once cambios en un mismo envío.

</details>

### Hoja de ruta

- Validación de audio TrueHD.

## Instalación

1. Descarga la IPA desde [Releases](https://github.com/pablokbg/NuvioMobile/releases/latest).
2. Fírmala e instálala con [SideStore](https://sidestore.io/) o una herramienta equivalente.
3. Concede el permiso de red local y conecta el iPhone y el receptor a la misma red.

La IPA se distribuye sin firmar y sin claves de servicios externos; las funciones que dependen de ellas, como la cuenta de Nuvio, no están disponibles. En aplicaciones firmadas con una cuenta gratuita de Apple, iOS bloquea la búsqueda DLNA habitual; en ese caso se consulta directamente a cada equipo de la red local.

## Compilación

**Requisitos:** macOS, Xcode 27, Java 17 y CocoaPods.

```bash
git clone --recurse-submodules https://github.com/pablokbg/NuvioMobile.git
cd NuvioMobile
./scripts/prepare-ios-dependencies.sh
(cd iosApp && pod install)
./scripts/build-ios-ipa.sh
```

| Directorio | Contenido |
|---|---|
| `composeApp/` | Interfaz y lógica de la aplicación, en Kotlin y Compose Multiplatform |
| `iosApp/` | Proyecto de Xcode y código nativo en Swift |
| `iosApp/iosApp/Cast/` | Implementación de DLNA, Google Cast y AirPlay |
| `iosApp/iosAppTests/` | Pruebas de iOS |

## English

Unofficial fork of [Nuvio](https://github.com/NuvioMedia/NuvioMobile), based on [mbpictures/NuvioMobile](https://github.com/mbpictures/NuvioMobile), with improved TV casting over DLNA/UPnP, Google Cast and AirPlay. This fork is iOS only: the Android and desktop code has been removed. The project is in beta: features are tested as they are developed. See the compatibility table above for supported containers. Casting and subtitles over the three protocols have been checked on iPhone with physical receivers. Subtitle style follows the app settings while casting; some DLNA receivers ignore colour and size. Unsigned builds are available in [Releases](https://github.com/pablokbg/NuvioMobile/releases/latest).

## Licencia y créditos

Distribuido bajo licencia [GPL-3.0](./LICENSE). Nuvio, su nombre y su logotipo pertenecen a [NuvioMedia](https://github.com/NuvioMedia/NuvioMobile).

Las capturas se han realizado en el simulador de iOS con un receptor de demostración. Muestran material adaptado de *Sintel*, *Tears of Steel* y *Big Buck Bunny* ([CC BY 3.0](https://creativecommons.org/licenses/by/3.0/)) y de *Spring*, *Cosmos Laundromat* y *Charge* ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)), © Blender Foundation / Blender Studio.

Los iconos temáticos son diseños no oficiales inspirados en los colores de cada título. Los nombres mencionados son marcas de sus respectivos propietarios, sin relación con este proyecto.

Nuvio no aloja ni distribuye contenido. Consulta el [aviso legal](https://nuvioapp.space/legal).
