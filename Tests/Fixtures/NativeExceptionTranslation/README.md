# Traducción nativa de Exception a excepción Ruby

`Scripts/ios-engine/test-exception-translation.py --workdir <directorio nuevo>` congela ambas engines y el before proporcionado por root. Extrae sin cambios el enum, mapping y cuerpos de raiseRbExc/nativeExceptionMessage/releaseNativeException. Incluye el Exception real; RbData es un array técnico de clases Ruby.

Cada caso inicia MRI Homebrew3.4 con ruby_sysinit/init/options+exec_node. El contador de delete observa sólo el puntero Exception real, sin modificar destructor. La inyección rb_str_new2 eleva una excepción Ruby antes de su API real: el control antiguo debe retener el dueño hasta terminar el hijo, el nuevo debe liberarlo una vez. Los casos comprueban todos los tipos, bytes UTF8/empty/long y semántica C-string ante NUL, GC activo, initializer que eleva/GC y allocator de clase que eleva tras liberar el nativo.

Plain y ASan/UBSan cubren el helper y host técnico; no instrumentan la biblioteca MRI. LeakSanitizer desactivado; el negativo tiene una fuga intencionada acotada, no se libera manualmente para producir PASS. No valida ABIs MRI18/19/31, bindings completos ni apps/juegos/dispositivos.
