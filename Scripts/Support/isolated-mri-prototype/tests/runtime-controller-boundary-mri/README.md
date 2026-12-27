# Gate real antes de destruir shState

Copia versionada de runtime-controller-dynamic-mri; la cohorte anterior permanece intacta. El shim sólo reenvía verifyCleanupBoundary() mediante una API C propia. El host llama el método real después de ruby_cleanup y antes de retireAfterCleanup en normal y at_exit. Extra lease requiere rechazo, cuarentena y cero llamadas a retire/destrucción; locale inválido conserva rollback sin verify.

Runner exige SHA explícitos de core receipt, broker y runtime CPP/H actuales. Compila un caller CLI puro y ejecuta una sola cohorte técnica en F4AA, apagándolo al final. No apps/juegos/dispositivos. No se destruye shState real en esta fixture: evidencia del gate previo y sus ramas, no certificación de todo el motor.
