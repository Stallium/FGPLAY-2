# Ideas futuras para FGplay

Este documento es únicamente un backlog de producto. Ninguna de estas ideas
forma parte de la integración de Nova, Realidea y Relict.

Escalas: esfuerzo `Bajo/Medio/Alto`; riesgo `Bajo/Medio/Alto` según la
probabilidad de regresión, dependencia externa o limitación de plataforma.

## Biblioteca

| # | Idea | Beneficio | Plataforma | Esfuerzo | Riesgo |
|---|---|---|---|---|---|
| 1 | Colecciones y etiquetas | Ordenar sagas, pendientes y favoritos | Ambas | Medio | Bajo |
| 2 | Búsqueda por motor, duración y estado | Encontrar juegos grandes rápidamente | Ambas | Bajo | Bajo |
| 3 | Portadas obtenidas del propio juego | Biblioteca reconocible sin subir datos | Ambas | Medio | Bajo |
| 4 | Vista de cuadrícula y lista densa | Adaptar la biblioteca a cada pantalla | Ambas | Bajo | Bajo |
| 5 | Historial de actividad por juego | Retomar la última partida y ver hábitos | Ambas | Medio | Bajo |
| 6 | Verificador de duplicados | Evitar importar dos veces la misma versión | Ambas | Medio | Bajo |
| 7 | Exportar/importar catálogo sin juegos | Migrar organización y ajustes entre equipos | Ambas | Medio | Medio |

## Controles

| # | Idea | Beneficio | Plataforma | Esfuerzo | Riesgo |
|---|---|---|---|---|---|
| 8 | Diseñador visual de controles táctiles | Colocar y dimensionar botones con precisión | iOS | Alto | Medio |
| 9 | Capas de controles por contexto | Cambiar botones entre mapa, menú y combate | iOS | Alto | Alto |
| 10 | Perfiles compartibles mediante archivo | Intercambiar mapeos sin tocar los juegos | Ambas | Medio | Medio |
| 11 | Macros de accesibilidad de un solo paso | Ejecutar combinaciones difíciles con un botón | Ambas | Medio | Medio |
| 12 | Calibración guiada de sticks y gatillos | Eliminar drift y zonas muertas incorrectas | Ambas | Medio | Bajo |
| 13 | Indicador del último input usado | Entender si manda teclado, táctil o mando | Ambas | Bajo | Bajo |

## Rendimiento

| # | Idea | Beneficio | Plataforma | Esfuerzo | Riesgo |
|---|---|---|---|---|---|
| 14 | Perfil automático por dispositivo | Elegir renderer y escala seguros al primer arranque | Ambas | Alto | Medio |
| 15 | Precarga adaptativa de mapas vecinos | Reducir tirones al cruzar puertas | Ambas | Alto | Alto |
| 16 | Caché persistente de shaders | Evitar microparones de compilación repetidos | Ambas | Alto | Alto |
| 17 | Presupuesto térmico configurable | Mantener batería y temperatura bajo control | iOS | Medio | Medio |
| 18 | Detector de busy-wait | Señalar scripts que consumen CPU sin avanzar | Ambas | Medio | Bajo |
| 19 | Comparador de ritmo 60/120 Hz | Certificar independencia del refresco automáticamente | Ambas | Alto | Medio |

## Accesibilidad

| # | Idea | Beneficio | Plataforma | Esfuerzo | Riesgo |
|---|---|---|---|---|---|
| 20 | Lector de diálogos opcional | Hacer jugables textos pequeños o extensos | Ambas | Alto | Medio |
| 21 | Ampliador temporal del framebuffer | Leer menús sin alterar la lógica del juego | Ambas | Medio | Medio |
| 22 | Filtros de daltonismo por juego | Distinguir estados basados solo en color | Ambas | Medio | Medio |
| 23 | Reducción de destellos | Atenuar transiciones potencialmente molestas | Ambas | Alto | Alto |
| 24 | Modo de controles para una mano | Facilitar sesiones con movilidad reducida | iOS | Medio | Bajo |
| 25 | Subtítulos del estado de audio | Mostrar música, efecto o alerta activa | Ambas | Alto | Medio |

## Guardados

| # | Idea | Beneficio | Plataforma | Esfuerzo | Riesgo |
|---|---|---|---|---|---|
| 26 | Línea temporal visual de backups | Encontrar una partida por momento y miniatura | Ambas | Alto | Medio |
| 27 | Notas y etiquetas en copias manuales | Recordar decisiones antes de restaurar | Ambas | Bajo | Bajo |
| 28 | Comparador de contenido de saves | Explicar diferencias sin editar el guardado | Ambas | Alto | Alto |
| 29 | Política de retención por juego | Dar más historial a partidas largas | Ambas | Bajo | Bajo |
| 30 | Sincronización cifrada opcional | Continuar una partida entre Mac, iPhone e iPad | Ambas | Alto | Alto |

## Comunidad

| # | Idea | Beneficio | Plataforma | Esfuerzo | Riesgo |
|---|---|---|---|---|---|
| 31 | Catálogo de compatibilidad firmado | Saber qué versión está probada antes de importar | Ambas | Alto | Alto |
| 32 | Informes anónimos opt-in | Priorizar fallos reales sin recopilar partidas | Ambas | Alto | Alto |
| 33 | Exportar ficha de certificación | Compartir pruebas y límites de un juego | Ambas | Medio | Bajo |
| 34 | Guías locales enlazadas por juego | Consultar ayuda sin abandonar la partida | Ambas | Medio | Medio |
| 35 | Recomendaciones de controles verificadas | Aplicar perfiles votados y revisados | Ambas | Alto | Alto |

## Mods y parches

| # | Idea | Beneficio | Plataforma | Esfuerzo | Riesgo |
|---|---|---|---|---|---|
| 36 | Gestor de overlays no destructivos | Activar parches sin modificar el original | Ambas | Alto | Alto |
| 37 | Orden y conflictos entre mods | Evitar sustituciones silenciosas de archivos | Ambas | Alto | Alto |
| 38 | Snapshot antes de cada cambio | Volver atrás si un mod rompe el juego | Ambas | Medio | Bajo |
| 39 | Verificación de firma y hash | Detectar paquetes alterados o incompletos | Ambas | Medio | Bajo |
| 40 | Modo de prueba desechable | Probar un mod sin tocar juego ni saves estables | Ambas | Alto | Medio |

## Diagnósticos

| # | Idea | Beneficio | Plataforma | Esfuerzo | Riesgo |
|---|---|---|---|---|---|
| 41 | Grabador circular de métricas | Conservar solo los segundos previos a un fallo | Ambas | Medio | Bajo |
| 42 | Asistente de diagnóstico guiado | Recoger evidencia reproducible paso a paso | Ambas | Medio | Bajo |
| 43 | Comparación automática entre versiones | Detectar qué actualización introdujo una regresión | Ambas | Alto | Medio |
| 44 | Visor de recursos faltantes | Mostrar ruta, capitalización y origen del fallo | Ambas | Medio | Bajo |
| 45 | Informe de salud de instalación | Revisar permisos, espacio, firma y helpers | Ambas | Medio | Bajo |

## Experiencia visual

| # | Idea | Beneficio | Plataforma | Esfuerzo | Riesgo |
|---|---|---|---|---|---|
| 46 | Temas por juego derivados de su portada | Personalización coherente y automática | Ambas | Medio | Bajo |
| 47 | Transiciones de biblioteca configurables | Dar continuidad sin afectar el framebuffer | Ambas | Bajo | Bajo |
| 48 | Modo salón para pantalla grande | Navegar desde el sofá usando solo mando | Mac | Alto | Medio |
| 49 | Dynamic Island/Live Activity discreta | Mostrar backup o importación en curso | iOS | Medio | Medio |
| 50 | Vista previa de presentación en ajustes | Comparar ajustar, rellenar y proporciones en vivo | Ambas | Medio | Bajo |
