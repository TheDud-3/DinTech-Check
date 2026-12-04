# Guía de uso de DinTech-Check

Esta guía explica cómo preparar el pendrive, revisar un equipo y entregar el reporte. El kit está pensado para técnicos que verifican PCs y notebooks reparadas antes de devolverlas.

> **Proyecto experimental:** el kit está en desarrollo. Probalo con supervisión y evaluá cada resultado con criterio técnico.

## Requisitos

- Windows 10 (versión 1507 o posterior) o Windows 11.
- Windows PowerShell 5.0 o superior.
- Un pendrive para el kit, con espacio libre para herramientas e informes.
- Internet solo en la PC donde se preparan las herramientas.
- Para generar el PDF del resumen: Edge, Chrome, Brave o Vivaldi. Es opcional.
- Para extraer smartmontools durante la preparación: 7-Zip instalado en la PC preparadora.

Iniciar.bat solicita permisos de administrador. Algunas opciones pueden realizar cambios o reiniciar el equipo; el programa muestra avisos antes de esas acciones.

## 1. Preparar el pendrive

1. Descargá el repositorio desde GitHub y copiá su contenido a una carpeta de trabajo o al pendrive.
2. En una PC con internet, ejecutá Preparar-Herramientas.bat. El script descarga las herramientas externas y las organiza en tools/.
3. Revisá el resultado en pantalla y en tools/preparar.log. Si una herramienta no se pudo preparar, corregí el motivo antes de depender de ella.
4. Si una descarga falla, seguí la URL y el nombre de archivo que indica el script, guardalo en descargas/ y volvé a ejecutarlo. El script comprueba el hash cuando hay uno fijado.
5. Para preparar solo algunas herramientas, ejecutá Preparar-Herramientas.bat -Solo Prime95,DiskSpd. Para volver a descargarlas y prepararlas, usá Preparar-Herramientas.bat -Forzar.

Algunas herramientas se descargan desde enlaces cuya versión puede cambiar. En esos casos, el instalador puede revisar la firma digital; para algunas, una firma ausente solo genera una advertencia. Revisá el resultado de preparación y no tomes esa advertencia como una verificación completa.

Las herramientas descargadas, la carpeta descargas/ y los reportes de clientes no se incluyen en GitHub.

## 2. Iniciar una revisión

1. Conectá el pendrive al equipo que vas a revisar.
2. Abrí Iniciar.bat y aceptá el aviso de Windows si corresponde.
3. Escribí el nombre del cliente y la falla informada. Podés dejar esos campos vacíos.
4. Revisá la ficha técnica y elegí una opción del menú:

| Opción | Uso |
|---|---|
| 1. Reporte base | Inventario y chequeos de Windows, controladores, discos, eventos, red y seguridad. |
| 2. Pruebas de estrés | Carga CPU, GPU y disco según las fases elegidas. Elegí la duración según el caso y vigilá el equipo. |
| 3. Pruebas interactivas | Revisá pantalla, teclado, touchpad/mouse, audio, cámara y conexiones manualmente. |
| 4. Memoria y discos | SMART, pruebas de RAM, diagnóstico de memoria de Windows, MemTest86 y lectura de superficie. |
| 5. Modo entrega | Reporte base rápido y estrés rápido. |
| 6. Todo seguido | Reporte base, estrés y pruebas interactivas. |

La primera vez que uses herramientas de estrés en un equipo, la opción “Prueba de humo” permite comprobar que arranquen antes de elegir una carga más larga.

## 3. Antes de las pruebas que exigen el equipo

- Conectá el cargador en una notebook, dejá libres las ventilaciones y no uses el equipo mientras corre la carga.
- Guardá el trabajo y cerrá programas antes de probar.
- El estrés puede producir ruido, calor y lentitud. Supervisá el proceso y detenelo si algo parece anormal.
- El corte automático por temperatura depende de que haya sensores válidos. Si la temperatura no está disponible, el reporte debe indicarlo; no asumas que hubo protección térmica.
- Las opciones de diagnóstico de memoria pueden reiniciar el equipo.

**Atención:** preparar MemTest86 con imageUSB borra el pendrive que selecciones. Elegí un pendrive aparte y confirmá que no contiene archivos que necesites. El Diagnóstico de memoria de Windows programa una prueba y reinicia el equipo.

El uso de PawnIO para sensores puede instalar temporalmente un controlador después de pedir permiso. Si una corrida se interrumpe, seguí el aviso de limpieza que muestre el próximo inicio.

## 4. Pruebas interactivas

Seguí las indicaciones de cada página y marcá cada prueba como funciona, falla o no probada. Para probar los puertos USB necesitás otro pendrive; la prueba escribe y lee datos de verificación. Cámara y micrófono dependen de los permisos del navegador. Si no se habilitan, registrá la prueba como no disponible o usá una comprobación manual apropiada.

En las pruebas manuales, elegí “Falla” solo cuando hayas observado el problema. Agregá una nota breve que describa qué viste.

## 5. Leer y compartir los reportes

Los resultados normalmente quedan bajo:

    Reportes/Cliente/Equipo/Corrida/

Si el pendrive no permite escribir, el programa informa otra ubicación, normalmente dentro de la carpeta temporal de Windows. Al terminar una etapa se abre su reporte. Según las pruebas, vas a encontrar archivos HTML, JSON, texto, logs y capturas.

- **OK:** prueba realizada sin hallazgos.
- **Aviso:** dato que conviene considerar.
- **Por revisar:** posible falso positivo o resultado que requiere confirmación.
- **Falla:** hallazgo que el kit considera confirmado.
- **No disponible:** no se pudo realizar la prueba; no equivale a una falla.
- **Info / Manual:** dato informativo o acción manual.

El resumen para el cliente es resumen_cliente.html. El PDF es opcional y requiere un navegador Chromium. El semáforo orienta: la decisión de entregar el equipo sigue siendo del técnico.

Los reportes pueden contener el nombre del cliente, números de serie, identificadores del equipo y detalles del sistema. Compartí solo el resumen necesario y revisalo antes de enviarlo. El archivo .gitignore excluye Reportes/ del control de versiones local, pero no cifra los archivos ni evita que se compartan por otros medios.

## 6. Compartir una prueba con la comunidad

Podés [abrir un reporte de prueba en GitHub](https://github.com/TheDud-3/DinTech-Check/issues/new?template=reportar-prueba.yml). El formulario te va a pedir la versión, la versión de Windows, qué probaste, qué esperabas y qué ocurrió.

Los reportes de GitHub son públicos. Antes de enviar, quitá nombres de clientes, números de serie, identificadores y cualquier dato privado de texto, capturas o archivos. Adjuntá solo material revisado y anonimizado.

## 7. Verificaciones del repositorio

Para ejecutar los chequeos incluidos en el kit, abrí una consola en la carpeta del repositorio y ejecutá Verificar-Kit.bat. GitHub Actions también ejecuta esos chequeos y una prueba del estado compartido. Son verificaciones automatizadas acotadas; no sustituyen una revisión en un equipo Windows real.

Para una explicación de los módulos y las decisiones de diseño, consultá [PROYECTO.md](PROYECTO.md).
