# DinTech-Check

Kit portable (en un pendrive) para **verificar PC y notebooks reparadas antes de entregarlas**. Lo usa el taller DinTech (Villa Elvira, La Plata): se enchufa, se corre, y deja un reporte claro con semáforo que dice si el equipo está bien, qué hay que corregir y qué quedó sin probar.

> Está hecho en PowerShell, funciona **sin internet** en la PC del cliente y **no instala ni modifica nada sin permiso**.

> **Estado del repositorio:** por ahora contiene la documentación. El código del kit (`Iniciar.bat`, `Principal.ps1`, `lib\`, `web\`, `tests\`, `.github\`) se sube desde la PC siguiendo [docs/COMO-ACTUALIZAR.md](docs/COMO-ACTUALIZAR.md).

## Qué hace

| Etapa | Qué revisa |
|---|---|
| **1. Reporte base** | Ficha técnica, Windows y activación, drivers, Windows Update, DISM/SFC, discos (SMART, espacio, TRIM), eventos y estabilidad, seguridad, programas de inicio, red, batería. |
| **2. Pruebas de estrés** | CPU y RAM (Prime95), GPU (FurMark), CPU+GPU juntas, disco (DiskSpd), prueba de GPU y VRAM (opcional). Mide temperaturas y frecuencia, corta si se pasa de temperatura y hace gráficos. |
| **3. Pruebas interactivas** | Pantalla, teclado, touchpad/mouse, audio, cámara y puertos USB, con páginas HTML offline y botones Funciona / Falla / No probado. |
| **4. Memoria y discos** | Autotest SMART, prueba de RAM propia (con autocomprobación), Diagnóstico de memoria de Windows, MemTest86, lectura de superficie del disco. |
| **Verificador de CPU propio** | Complemento de Prime95: cuando Prime95 no deja verificaciones, repite SHA-256, compresión, enteros grandes y coma flotante y compara con un resultado de referencia. |
| **Reporte para el cliente** | Banner de veredicto, conclusión en palabras simples (hardware vs sistema), «Qué hacer», resumen de una página para WhatsApp (HTML y PDF) e historial por equipo. |

## Cómo se usa (resumen)

1. Armá el pendrive: corré `Preparar-Herramientas.bat` **una vez, con internet**. Baja las herramientas externas de sus sitios oficiales y verifica hash o firma digital.
2. En la PC a revisar, abrí `Iniciar.bat` (se eleva solo a administrador).
3. Poné cliente y falla, elegí del menú y esperá.
4. Los reportes quedan en `Reportes\Cliente\Equipo\Corrida\` (HTML, JSON, logs y capturas).
5. Para el cliente: `resumen_cliente.html` / `.pdf`, o `Resumen-Cliente.bat` para cargar n.º de orden y notas.

## Cómo se lee el resultado

Seis estados, más uno para evitar falsos positivos:

| Estado | Significa |
|---|---|
| ✅ OK | Probado y sin problemas |
| ⚠️ Aviso | Algo a tener en cuenta |
| 🔎 Por revisar | Posible falso positivo o a confirmar |
| ❌ Falla | Solo con **evidencia confirmada** |
| ➖ No disponible | La prueba no pudo hacerse (no es culpa del equipo) |
| ℹ️ Info / ☐ Manual | Informativo / a hacer a mano |

El semáforo es una ayuda para decidir: **la decisión de entregar es del técnico**.

## Requisitos

- Windows 10 (1507 o posterior, incluye LTSB/LTSC) o Windows 11. **Windows PowerShell 5.0 o superior** (no hace falta PowerShell 7).
- Para el PDF del resumen: un navegador Chromium (Edge, Chrome, Brave o Vivaldi). Es opcional.

## Estructura del repositorio

```
Iniciar.bat, Principal.ps1, Preflight.ps1, config.json   punto de entrada y menú
lib\        módulos de cada etapa, reportes, estado compartido
web\        páginas HTML de las pruebas interactivas
tests\      chequeos de las reglas del kit y pruebas
docs\       explicación del proyecto
```

`tools\`, `descargas\` y `Reportes\` **no se suben a GitHub** (ver `.gitignore`): las herramientas externas tienen sus propias licencias y los reportes tienen datos de clientes.

## Verificar el código

```
Verificar-Kit.bat
```

Revisa BOM y CRLF, ASCII en los `.bat`, que no haya sintaxis de PowerShell 7, que se use CIM y no WMIC, y variables que solo difieren en mayúsculas. Lo mismo corre solo en GitHub Actions (`.github/workflows/tests.yml`).

## Más información

- [Explicación completa del proyecto](docs/PROYECTO.md)
- [Cómo actualizar este repositorio (paso a paso)](docs/COMO-ACTUALIZAR.md)

## Créditos y licencias

- Herramientas externas (no se redistribuyen, se descargan de sus sitios oficiales): Prime95, FurMark, DiskSpd, LibreHardwareMonitor, PawnIO, Sysinternals Autoruns, smartmontools, MemTest86 y CPU-Z.
- Varias ideas y tablas se inspiran en [OpenSTD](https://github.com/delacruzduy-create/openstd) (licencia MIT). El crédito está en `NOTICE.txt`.
- Licencia de este proyecto: **todavía sin definir** (por ahora, todos los derechos reservados). Definila antes de hacer público el repositorio.
