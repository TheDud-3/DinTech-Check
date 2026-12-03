# DinTech-Check: explicación del proyecto

## 1. Para qué existe

Cuando se entrega una PC o notebook reparada, hay que estar seguro de que quedó bien. Hacerlo a mano toma tiempo y es fácil olvidar algo. DinTech-Check automatiza esa verificación y deja evidencia: un reporte que el técnico revisa y un resumen simple para el cliente.

Principios:

- **Honestidad antes que tranquilidad.** Una herramienta que no arranca no es una falla del equipo. Un «OK» sin evidencia no es OK.
- **El técnico decide.** El kit informa y recomienda; no decide la entrega.
- **Sin sorpresas en el equipo del cliente.** No instala ni modifica nada sin permiso; todo cambio (driver de sensores, plan de energía, registro) se registra y se revierte.
- **Funciona sin internet** en la PC del cliente.

## 2. Reglas de diseño

1. Compatible con Windows PowerShell 5.0 o superior. Nada de sintaxis de PowerShell 7 (`?:`, `&&`, `||`, `?.`, `-Parallel`). Se usa CIM, no WMIC.
2. Los `.ps1` se guardan en UTF-8 con BOM y saltos CRLF; los `.bat` solo ASCII y CRLF; `LEEME.txt` ASCII.
3. En PowerShell las variables no distinguen mayúsculas: nunca `$s` y `$S` en la misma función.
4. Cada chequeo va en `try/catch` y devuelve un estado; un módulo que falla no corta el resto.
5. **FAIL solo con evidencia confirmada.** Una herramienta que no inicia, o se cierra sin evidencia que lo corrobore, es NA. Un código de salida NTSTATUS (≥ 0xC0000000, salvo 0xC000013A = Ctrl+C) cuenta como evidencia solo si el proceso ya había trabajado.
6. Un sensor que informa 0 °C no es un dato. Siempre se muestra la fuente de la temperatura.
7. No parsear texto localizado si existe API, cmdlet o JSON (por ejemplo `smartctl -j`).
8. Respetar licencias: no se redistribuyen herramientas de terceros; se bajan de sitios oficiales con hash o firma verificados.
9. Si hay servidor local (panel web): solo `127.0.0.1`, token de sesión, endpoints fijos, jamás aceptar comandos ni rutas desde la página.

## 3. Flujo

1. `Iniciar.bat` se auto-eleva, elige PowerShell de 64 bits y lanza `Principal.ps1`.
2. Pregunta cliente y falla, corre el **Preflight** (revisa requisitos y restos de corridas anteriores) y muestra una ficha rápida.
3. Menú: reporte base, estrés, interactivas, memoria y discos, modo entrega (base + estrés rápido), todo seguido.
4. Cada etapa genera `reporte*.html` y `resultados*.json` en la carpeta de la corrida; al guardar se actualiza el resumen del cliente y el índice del equipo.

Carpetas de salida: `Reportes\Cliente\Equipo\Corrida\` con `reporte*.html`, `resumen_cliente.html/.pdf`, `resultados*.json`, `ficha_tecnica`, `estres\`, `capturas\`, `logs\`.

## 4. Módulos (carpeta `lib`)

| Módulo | Función |
|---|---|
| `Common.ps1` | Utilidades, estados, log, comprobaciones comunes |
| `Etapa1*.ps1` | Reporte base (ficha, sistema, drivers, discos, eventos, seguridad, red, energía) |
| `Etapa2.ps1`, `Etapa2b.ps1` | Estrés: CPU, RAM, GPU, disco; temperaturas; clasificación de cierres |
| `CpuTest.ps1` | Verificador de CPU propio (C# compilado una sola vez) |
| `GpuPropia.ps1` | Prueba de GPU y VRAM (opcional, herramienta externa) |
| `Etapa3.ps1`, `Servidor.ps1`, `web\` | Pruebas interactivas con servidor local |
| `Etapa4.ps1`, `RamTest.ps1`, `Superficie.ps1`, `Smart.ps1` | Memoria y discos |
| `Equipo.ps1` | Clientes, equipos, carpetas e índice de historial |
| `Reporte.ps1` | Reportes HTML, veredicto, «Qué hacer», resumen para el cliente, PDF |
| `Estado.ps1` | Estado compartido (base del futuro panel web) |

## 5. El verificador de CPU propio

Complemento de Prime95, no un reemplazo. Lo usa el kit solo cuando Prime95 no deja verificaciones.

- Un hilo por procesador lógico (fijado con afinidad), para detectar *cuál* núcleo falla.
- Cuatro cálculos en bucle: SHA-256, compresión, enteros grandes y coma flotante, comparados con una referencia calculada al inicio.
- **Autocomprobación**: antes de empezar valida SHA-256 con un resultado conocido y exige detectar un error inyectado a propósito.
- Si detecta un error, repite la prueba para confirmar: se repite = FALLA, no se repite = POR REVISAR.

## 6. El reporte para el cliente

- Banner de veredicto y conclusión en palabras simples, separando **hardware** (las piezas) de **sistema** (Windows y programas).
- «Qué hacer»: fallas primero, con una acción sugerida por cada ítem.
- Campos de n.º de orden y notas del técnico.
- Resumen de una página para WhatsApp (HTML imprimible y PDF generado con un navegador Chromium, experimental).
- Cobertura de RAM como porcentaje de la instalada.
- Modo oscuro automático; al imprimir siempre sale claro.

## 7. Historia del desarrollo

El proyecto se desarrolló por pasos, probando cada uno en equipos reales:

| Paso | Versión | Tema |
|---|---|---|
| 1 | 0.7 | Reporte base honesto (estado «Por revisar», SMART con JSON, sin falsos positivos) |
| 2 | 0.8 | Estrés honesto (GPU integrada vs dedicada, FAIL solo con evidencia) |
| 3 | 0.9 | Cliente, equipo, carpetas y perfil |
| 4 | 1.0 | Temperaturas y ciclo de vida del driver de sensores |
| 5 y 6 | 1.1 y 1.2 | Pruebas interactivas con servidor local y capturas |
| 7 | 1.3 | Lectura de superficie del disco |
| 8 | 1.4 | Prueba de GPU y VRAM |
| 9 | 1.5 | Reporte para el cliente |
| 10 | 1.6 | Verificador de CPU propio |
| 11 | 1.7 | Estado compartido y tests automáticos |
| 12 | 2.0 | Panel web local (pendiente, opcional) |

Lecciones que dieron forma a las reglas: un sensor en 0 °C se tomó como dato válido; un regex confundió una columna de SMART con una falla; una herramienta que no iniciaba se marcó como falla de hardware; un «OK» sin evidencia daba falsa tranquilidad; un mismo disco aparecía por dos rutas y se contaba doble.

## 8. Qué NO hace

- No repara nada (por ahora): solo diagnostica.
- No prueba el 100 % de la RAM ni de la VRAM desde Windows.
- No detecta una tecla rota si nadie la presiona (queda «no probada»).
- No garantiza cero falsos positivos; por eso existe el estado «Por revisar».
