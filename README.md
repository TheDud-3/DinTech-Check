# DinTech-Check

Kit portable en PowerShell para **verificar PCs y notebooks reparadas antes de entregarlas**. Reúne chequeos automáticos y pruebas manuales, y guarda reportes para el técnico y un resumen para el cliente.

> **Proyecto experimental:** DinTech-Check está en desarrollo y todavía necesita pruebas en equipos reales. Usalo con criterio técnico, supervisá cada prueba y revisá los resultados antes de tomar decisiones sobre un equipo.

Funciona sin internet en el equipo revisado una vez preparadas las herramientas. Iniciar.bat solicita permisos de administrador. Otras opciones pueden instalar temporalmente un controlador con permiso, reiniciar el equipo o borrar el pendrive seleccionado para preparar MemTest86. La guía detalla esos casos.

**Estado del proyecto:** el repositorio contiene el código fuente, las páginas de pruebas, los chequeos automatizados y la documentación. Las herramientas descargadas, descargas/ y Reportes/ se mantienen fuera de GitHub.

## Qué hace

| Etapa | Qué revisa |
|---|---|
| **1. Reporte base** | Ficha técnica, Windows y activación, controladores, Windows Update, DISM/SFC opcional, discos, eventos, seguridad, programas de inicio, red y batería. |
| **2. Pruebas de estrés** | CPU y RAM con Prime95, GPU con FurMark, carga conjunta y disco con DiskSpd. La prueba de GPU y VRAM es opcional. Registra sensores y gráficos cuando están disponibles. |
| **3. Pruebas interactivas** | Pantalla, teclado, touchpad/mouse, audio, cámara y conexiones mediante páginas locales y revisión manual. |
| **4. Memoria y discos** | Autotests SMART, prueba propia de RAM, Diagnóstico de memoria de Windows, MemTest86 y lectura de superficie. |
| **Verificador de CPU propio** | Complementa Prime95 con cálculos repetidos y autocomprobación. |
| **Reporte para el cliente** | Veredicto, conclusión en palabras simples, acciones sugeridas, resumen HTML/PDF e historial por equipo. |

## Primeros pasos

1. Descargá el repositorio y copiá sus archivos a una carpeta de trabajo o al pendrive.
2. En una PC con internet, ejecutá Preparar-Herramientas.bat. Revisá el resultado en pantalla y en tools/preparar.log; algunas herramientas requieren 7-Zip en esa PC.
3. Conectá el pendrive al equipo revisado y abrí Iniciar.bat. Ingresá el cliente y la falla informada, y elegí una etapa del menú.
4. Supervisá las pruebas de estrés. Antes de usar el kit por primera vez en un equipo nuevo, podés elegir la prueba de humo para comprobar que las herramientas arrancan.
5. Consultá los reportes creados en Reportes/Cliente/Equipo/Corrida/. Si el pendrive no permite escribir, el programa informa la ubicación alternativa.

Para los pasos completos, requisitos y precauciones, consultá la [Guía de uso](docs/GUIA-DE-USO.md).

## Reportar una prueba

Si probaste el kit, podés [dejar un reporte de prueba en GitHub](https://github.com/TheDud-3/DinTech-Check/issues/new?template=reportar-prueba.yml). El formulario pide la versión, el entorno, qué probaste y qué resultado obtuviste.

**Los reportes de GitHub son públicos.** No subas reportes completos, nombres de clientes, números de serie, identificadores ni capturas sin revisar y anonimizar. Compartí solo la información técnica necesaria.

## Cómo interpretar los resultados

| Estado | Significado |
|---|---|
| ✅ OK | Probado y sin hallazgos. |
| ⚠️ Aviso | Dato que conviene considerar. |
| 🔎 Por revisar | Resultado que puede ser un falso positivo o requiere confirmación. |
| ❌ Falla | Hallazgo que el kit considera confirmado. |
| ➖ No disponible | La prueba no pudo hacerse; no equivale a una falla. |
| ℹ️ Info / ☐ Manual | Información o prueba a realizar manualmente. |

El semáforo ayuda a decidir; la decisión de entregar el equipo sigue siendo del técnico. Una lectura de temperatura automática depende de que el sensor esté disponible, y las pruebas desde Windows no cubren toda la RAM o VRAM.

## Requisitos

- Windows 10 (1507 o posterior, incluye LTSB/LTSC) o Windows 11.
- Windows PowerShell 5.0 o superior.
- Internet en la PC preparadora, no en la PC revisada.
- Para el PDF: Edge, Chrome, Brave o Vivaldi. Es opcional.

## Estructura

- Archivos de inicio y menú: Iniciar.bat, Principal.ps1, Preflight.ps1 y config.json.
- lib/: módulos de chequeos, estrés, reportes e historial.
- web/: páginas locales para pruebas interactivas.
- tests/: reglas estáticas y pruebas del estado compartido.
- docs/: [guía de uso](docs/GUIA-DE-USO.md) y [explicación del proyecto](docs/PROYECTO.md).

Las carpetas tools/, descargas/ y Reportes/ no se suben al repositorio. Los reportes pueden contener nombres de clientes, números de serie e información del equipo; revisalos antes de compartirlos. El archivo .gitignore evita agregarlos por accidente mediante Git, pero no cifra los datos.

## Verificar el repositorio

Ejecutá Verificar-Kit.bat en Windows para revisar formato, análisis de sintaxis de PowerShell y reglas del proyecto. GitHub Actions ejecuta estos chequeos con Windows PowerShell 5.1 y PowerShell 7, además de una prueba del estado compartido. La automatización no sustituye las pruebas en un equipo Windows real.

## Créditos y licencias

- Las herramientas externas (Prime95, FurMark, DiskSpd, LibreHardwareMonitor, PawnIO, Autoruns, smartmontools, MemTest86 y CPU-Z) se descargan por separado; no se redistribuyen aquí.
- Algunas ideas y tablas se inspiran en [OpenSTD](https://github.com/delacruzduy-create/openstd), bajo licencia MIT. El crédito está en NOTICE.txt.
- La licencia del proyecto está en LICENCE.
