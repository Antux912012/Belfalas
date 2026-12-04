desktop_file = i18n.merge_file (
    input: app_id + '.desktop.in',
    output: app_id + '.desktop',
    type: 'desktop',
    po_dir: join_paths (meson.project_source_root (), 'po'),
    install: true,
    install_dir: join_paths (get_option ('datadir'), 'applications')
)

metainfo_file = i18n.merge_file (
    input: app_id + '.metainfo.xml.in',
    output: app_id + '.metainfo.xml',
    po_dir: join_paths (meson.project_source_root (), 'po'),
    install: true,
    install_dir: join_paths (get_option ('datadir'), 'metainfo')
)

install_data (
    app_id + '.gschema.xml',
    install_dir: join_paths (get_option ('datadir'), 'glib-2.0', 'schemas')
)

install_data (
    app_id + '.mime.xml',
    install_dir: join_paths (get_option ('datadir'), 'mime', 'packages')
)

install_data (
    join_paths ('icons', app_id + '.svg'),
    install_dir: join_paths (get_option ('datadir'), 'icons', 'hicolor', 'scalable', 'apps')
)

install_data (
    join_paths ('icons', 'hicolor', '256x256', 'apps', app_id + '.png'),
    install_dir: join_paths (get_option ('datadir'), 'icons', 'hicolor', '256x256', 'apps')
)

install_data (
    join_paths ('icons', 'hicolor', '512x512', 'apps', app_id + '.png'),
    install_dir: join_paths (get_option ('datadir'), 'icons', 'hicolor', '512x512', 'apps')
)

install_data (
    join_paths ('icons', app_id + '-symbolic.svg'),
    install_dir: join_paths (get_option ('datadir'), 'icons', 'hicolor', 'symbolic', 'apps')
)

# Install CC-BY-SA-3.0 pattern PNGs + LISENCE.txt as standalone data files (NEVER in GResource)
install_subdir (
    'patterns',
    install_dir: join_paths (get_option ('datadir'), 'belfalas')
)

belfalas_resources = gnome.compile_resources (
    'belfalas-resources',
    'belfalas.gresource.xml',
    source_dir: meson.current_source_dir ()
)
