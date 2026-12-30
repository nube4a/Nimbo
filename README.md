<img src="icono/nimbo-icono.png" width="128" alt="Icono de Nimbo">

# Nimbo

Una app para el notch de la Mac, con una nubecita.

- Controla Apple Music y Spotify desde el notch, con el volumen de la Mac.
- Muestra carátula y letra en la pantalla de bloqueo.
- Pantalla completa con la canción.
- Tareas (Recordatorios de Apple), una nota de Apple Notas y temporizador.
- En las Mac sin notch aparece como una pastilla arriba.

## Capturas

| Música en el notch | Tareas |
| --- | --- |
| <img src="docs/nimbo-musica.png" alt="Panel de música"> | <img src="docs/nimbo-tareas.png" alt="Panel de tareas"> |

**Pantalla de bloqueo**

<img src="docs/nimbo-bloqueo-fondo.png" alt="Reproductor sobre la pantalla de bloqueo">

**Pantalla completa**

| Carátula | Con letra |
| --- | --- |
| <img src="docs/nimbo-bloqueo.png" alt="Carátula a pantalla completa"> | <img src="docs/nimbo-letra.png" alt="Letra a pantalla completa"> |

## Compilar

Necesita macOS 15 o posterior y las Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/nube4a/Nimbo.git
cd Nimbo
sh compilar.sh
open Nimbo.app
```

La app no está firmada con una cuenta de desarrollador. Al abrirla, macOS pide permisos para controlar Música, Spotify, Notas y Recordatorios.

## Aviso

La ventana sobre la pantalla de bloqueo usa una API privada de macOS (SkyLight). Puede dejar de funcionar con una actualización y no sirve para la App Store.

Proyecto personal hecho por Cris (nube4a), estudiante de Ingeniería Informática.
