conf = configuration_data ()
conf.set_quoted ('APP_ID', app_id)
conf.set_quoted ('VERSION', meson.project_version ())
conf.set_quoted ('GETTEXT_PACKAGE', gettext_package)
conf.set_quoted ('LOCALEDIR', join_paths (get_option ('prefix'), get_option ('localedir')))
conf.set_quoted ('DATADIR', join_paths (get_option ('prefix'), get_option ('datadir')))
conf.set_quoted ('RESOURCE_PATH', '/io/github/Antux912012/Belfalas')

config_vala = configure_file (
    input: 'config.vala.in',
    output: 'config.vala',
    configuration: conf
)

core_sources = files (
    'Models/AspectRatio.vala',
    'Models/Gradient.vala',
    'Models/ThemePreset.vala',
    'Models/SlideLayoutPreset.vala',
    'Models/CanvasItemModel.vala',
    'Models/SlideModel.vala',
    'Models/WebDeckModel.vala',
    'Models/BeamerDeckModel.vala',
    'Models/Presentation.vala',
    'Services/AssetStore.vala',
    'Services/Settings.vala',
    'Services/Utils.vala',
    'Services/IProjectStorage.vala',
    'Services/ArchiveStorage.vala',
    'Services/SpiceImporter.vala',
    'Services/HistoryManager.vala',
    'Services/ThemeProjector.vala',
    'Services/MarkdownRenderer.vala',
    'Services/ElrondAiService.vala',
    'Services/Elrond/ElrondHardwareProbe.vala',
    'Services/Elrond/ElrondOptimizer.vala',
    'Services/Elrond/LocalModelManager.vala',
    'Services/Elrond/ElrondEngineController.vala',
    'Engines/Beamer/BeamerLogParser.vala',
)

core_deps = [
    glib_dep,
    gobject_dep,
    gio_dep,
    gee_dep,
    json_glib_dep,
    soup_dep,
    archive_dep,
    cmark_gfm_dep,
    cmark_gfm_ext_dep,
    cmark_gfm_vapi,
    posix_dep,
    gtk_dep,
    m_dep,
]

belfalas_core = static_library (
    'belfalas_core',
    [config_vala, core_sources],
    dependencies: core_deps,
    install: false
)

belfalas_core_dep = declare_dependency (
    link_with: belfalas_core,
    include_directories: include_directories ('.'),
    dependencies: core_deps
)

engine_shared_sources = files (
    'Services/ExportService.vala',
    'Services/OfficeInteropService.vala',
    'Engines/Canvas/CanvasRenderer.vala',
    'Engines/Web/WebPreviewView.vala',
    'Engines/Beamer/BeamerCompiler.vala',
)

engine_shared_deps = [
    belfalas_core_dep,
    adw_dep,
    webkit_dep,
    poppler_dep,
    cairo_dep,
    pango_dep,
    pangocairo_dep,
]

belfalas_engine_shared = static_library (
    'belfalas_engine_shared',
    engine_shared_sources,
    dependencies: engine_shared_deps,
    install: false
)

belfalas_engine_shared_dep = declare_dependency (
    link_with: belfalas_engine_shared,
    include_directories: include_directories ('.'),
    dependencies: engine_shared_deps
)

app_sources = files (
    'Application.vala',
    'Window.vala',
    'Services/ClipboardService.vala',
    'Services/StudioCoordinator.vala',
    'Engines/Canvas/CanvasLayout.vala',
    'Engines/Canvas/GrabberHandle.vala',
    'Engines/Canvas/CanvasItemWidget.vala',
    'Engines/Canvas/ShapeItemWidget.vala',
    'Engines/Canvas/ImageItemWidget.vala',
    'Engines/Canvas/TextItemWidget.vala',
    'Engines/Canvas/SlideTextureCache.vala',
    'Engines/Canvas/CanvasView.vala',
    'Engines/Web/SourceBufferUndoContext.vala',
    'Engines/Web/WebStudioView.vala',
    'Engines/Beamer/BeamerPreviewView.vala',
    'Engines/Beamer/BeamerStudioView.vala',
    'Widgets/ColorPicker/ColorButton.vala',
    'Widgets/ColorPicker/ColorPopover.vala',
    'Widgets/WelcomeView.vala',
    'Widgets/TemplateChooserDialog.vala',
    'Widgets/SlideSidebar.vala',
    'Widgets/SlideSorterView.vala',
    'Widgets/InspectorPanel.vala',
    'Widgets/PresenterNotesBar.vala',
    'Widgets/PreferencesDialog.vala',
    'Widgets/ThemeSelectorWidget.vala',
    'Widgets/AccentColorSelectorWidget.vala',
    'Widgets/CommandPaletteDialog.vala',
    'Widgets/ElrondChatPanel.vala',
    'Widgets/ElrondAssistantDialog.vala',
    'Widgets/MathChemEditorDialog.vala',
    'Widgets/MermaidFlowStudioDialog.vala',
    'Widgets/CitationPickerDialog.vala',
    'Widgets/TourDialog.vala',
    'Widgets/RibbonFactory.vala',
    'Widgets/AudienceWindow.vala',
    'Widgets/PresenterWindow.vala',
)

executable (
    app_id,
    [app_sources, belfalas_resources],
    dependencies: [
        belfalas_engine_shared_dep,
        gtksource_dep,
    ],
    install: true
)

subdir ('Tests')
