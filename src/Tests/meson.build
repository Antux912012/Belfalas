test_env = environment ()
test_env.set ('BELFALAS_DATADIR', join_paths (meson.project_source_root (), 'data'))
test_env.set ('BELFALAS_FIXTURES_DIR', join_paths (meson.current_source_dir (), 'fixtures'))

tests = [
    ['gradient-test', 'GradientTest.vala'],
    ['archive-storage-test', 'ArchiveStorageTest.vala'],
    ['spice-import-test', 'SpiceImportTest.vala'],
    ['theme-layout-test', 'ThemeAndLayoutTest.vala'],
    ['wcag-contrast-test', 'WcagContrastTest.vala'],
    ['history-manager-test', 'HistoryManagerTest.vala'],
    ['markdown-renderer-test', 'MarkdownRendererTest.vala'],
    ['clock-format-test', 'ClockFormatTest.vala'],
    ['beamer-log-parser-test', 'BeamerLogParserTest.vala'],
    ['elrond-ai-test', 'ElrondAiTest.vala'],
]

foreach t : tests
    exe = executable (
        t[0],
        files (t[1]),
        dependencies: [belfalas_core_dep],
        install: false
    )
    test (t[0], exe, env: test_env)
endforeach

canvas_export_exe = executable (
    'canvas-export-test',
    files ('CanvasExportTest.vala'),
    dependencies: [belfalas_engine_shared_dep],
    install: false
)
test ('canvas-export-test', canvas_export_exe, env: test_env)

beamer_compile_exe = executable (
    'beamer-compile-test',
    files ('BeamerCompileTest.vala'),
    dependencies: [belfalas_engine_shared_dep],
    install: false
)
test ('beamer-compile-test', beamer_compile_exe, env: test_env)

office_interop_exe = executable (
    'office-interop-test',
    files ('OfficeInteropTest.vala'),
    dependencies: [belfalas_engine_shared_dep],
    install: false
)
test ('office-interop-test', office_interop_exe, env: test_env)

enhancement_plan_exe = executable (
    'enhancement-plan-test',
    files ('EnhancementPlanTest.vala'),
    dependencies: [belfalas_engine_shared_dep],
    install: false
)
test ('enhancement-plan-test', enhancement_plan_exe, env: test_env)
