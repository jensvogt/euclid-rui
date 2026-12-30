cmake_minimum_required(VERSION 3.16)

file(READ "${CMAKE_SOURCE_DIR}/version.txt" VERSION_STRING_RAW)
string(STRIP "${VERSION_STRING_RAW}" VERSION_STRING)

project(euclid-rui VERSION ${VERSION_STRING})

# Resolves the Qt Installer Framework config/package XML templates (dist/win32/installer/**/*.xml.in)
# against the version above and the current timestamp - mirrors ~/work/awsmock-qt-ui's
# CMakeLists.txt. Only meaningful for the Windows installer build, but harmless to run on every
# platform/configure (the generated .xml files are gitignored, regenerated each time).
string(TIMESTAMP RELEASE_DATE "%Y-%m-%d %H:%M:%S")

file(READ "${CMAKE_SOURCE_DIR}/dist/win32/installer/config/config.xml.in" _CONFIG_XML)
string(REPLACE "@VERSION_STRING@" "${VERSION_STRING}" _CONFIG_XML "${_CONFIG_XML}")
file(WRITE "${CMAKE_SOURCE_DIR}/dist/win32/installer/config/config.xml" "${_CONFIG_XML}")

file(READ "${CMAKE_SOURCE_DIR}/dist/win32/installer/packages/de.jensvogt.euclidrui/meta/package.xml.in" _PACKAGE_XML)
string(REPLACE "@VERSION_STRING@" "${VERSION_STRING}" _PACKAGE_XML "${_PACKAGE_XML}")
string(REPLACE "@RELEASE_DATE@" "${RELEASE_DATE}" _PACKAGE_XML "${_PACKAGE_XML}")
file(WRITE "${CMAKE_SOURCE_DIR}/dist/win32/installer/packages/de.jensvogt.euclidrui/meta/package.xml" "${_PACKAGE_XML}")

set(CMAKE_CXX_STANDARD 23)
set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)
set(CMAKE_AUTOUIC ON)

# Statically linked Qt 6.11 build; override with -DCMAKE_PREFIX_PATH=... if needed.
if(NOT DEFINED CMAKE_PREFIX_PATH)
    set(CMAKE_PREFIX_PATH "/opt/qt-static")
endif()

set(BUILD_SHARED_LIBS OFF)

find_package(Qt6 COMPONENTS
        Core
        Gui
        Network
        Svg
        Qml
        Quick
        QuickControls2
        QuickDialogs2
        WebSockets
        REQUIRED)

qt_standard_project_setup(REQUIRES 6.4)

# Keep the legacy "/" QML resource prefix: main.cpp and several QML files reference
# qrc:/EuclidRui/... directly. Switching to NEW (":/qt/qml/") would require updating those paths.
qt_policy(SET QTP0001 OLD)
qt_policy(SET QTP0004 NEW)

qt_add_executable(euclid-rui main.cpp
        AppSettings.h AppSettings.cpp
        client/EuclidBaseClient.h client/EuclidBaseClient.cpp
        client/VariantAttributes.h
        client/RequestSigner.h client/RequestSigner.cpp
        client/EamClient.h client/EamClient.cpp
        client/EmmClient.h client/EmmClient.cpp
        client/EqsClient.h client/EqsClient.cpp
        client/EsmClient.h client/EsmClient.cpp
        client/EssClient.h client/EssClient.cpp
        client/EtsClient.h client/EtsClient.cpp
        client/EdsClient.h client/EdsClient.cpp
        client/TransferClient.h client/TransferClient.cpp
        client/LogStreamClient.h client/LogStreamClient.cpp
        client/EapClient.h client/EapClient.cpp
        client/EagClient.h client/EagClient.cpp
        client/EnsClient.h client/EnsClient.cpp
        client/EkmClient.h client/EkmClient.cpp
        client/EkvClient.h client/EkvClient.cpp
        client/EmoClient.h client/EmoClient.cpp
        client/EadClient.h client/EadClient.cpp
)

set_source_files_properties(qml/components/DateFormat.qml PROPERTIES
        QT_QML_SINGLETON_TYPE TRUE
)
set_source_files_properties(qml/components/SizeFormat.qml PROPERTIES
        QT_QML_SINGLETON_TYPE TRUE
)
set_source_files_properties(qml/components/TextMatch.qml PROPERTIES
        QT_QML_SINGLETON_TYPE TRUE
)
set_source_files_properties(qml/components/Nav.qml PROPERTIES
        QT_QML_SINGLETON_TYPE TRUE
)
set_source_files_properties(qml/components/ResourceLimits.qml PROPERTIES
        QT_QML_SINGLETON_TYPE TRUE
)
set_source_files_properties(qml/components/Density.qml PROPERTIES
        QT_QML_SINGLETON_TYPE TRUE
)

qt_add_qml_module(euclid-rui
        URI EuclidRui
        VERSION 1.0
        QML_FILES
        qml/Main.qml
        qml/LoginDialog.qml
        qml/pages/DashboardPage.qml
        qml/pages/AnalyticsPage.qml
        qml/pages/AlertsPage.qml
        qml/pages/AlertRuleDetailsPage.qml
        qml/pages/SettingsPage.qml
        qml/pages/ModulePage.qml
        qml/pages/EamAccountsPage.qml
        qml/pages/EamNamespacesPage.qml
        qml/pages/EamUsersPage.qml
        qml/pages/EamUserDetailsPage.qml
        qml/pages/EamUserGroupDetailsPage.qml
        qml/pages/EamAccountDetailsPage.qml
        qml/pages/EamNamespaceDetailsPage.qml
        qml/pages/EamUserGroupsPage.qml
        qml/pages/EamRolesPage.qml
        qml/pages/EamRoleDetailsPage.qml
        qml/pages/EqsQueuesPage.qml
        qml/pages/EqsQueueDetailsPage.qml
        qml/pages/EqsMessagesPage.qml
        qml/pages/EqsMessageDetailsPage.qml
        qml/pages/EsmBucketsPage.qml
        qml/pages/EsmBucketDetailsPage.qml
        qml/pages/EsmObjectsPage.qml
        qml/pages/EssSecretsPage.qml
        qml/pages/EssSecretDetailsPage.qml
        qml/pages/EkvTablesPage.qml
        qml/pages/EkvTableDetailsPage.qml
        qml/pages/EapApplicationsPage.qml
        qml/pages/EapApplicationDetailsPage.qml
        qml/pages/EapNodesPage.qml
        qml/pages/EapNodeDetailsPage.qml
        qml/pages/EtsServersPage.qml
        qml/pages/EtsServerDetailsPage.qml
        qml/pages/EdsZonesPage.qml
        qml/pages/EdsZoneDetailsPage.qml
        qml/pages/WorkerLoadPage.qml
        qml/pages/EsmObjectDetailsPage.qml
        qml/pages/EnsTopicsPage.qml
        qml/pages/EnsTopicDetailsPage.qml
        qml/pages/EnsMessagesPage.qml
        qml/pages/EnsMessageDetailsPage.qml
        qml/pages/EkmKeysPage.qml
        qml/pages/EmmModulesPage.qml
        qml/pages/EmmModuleDetailsPage.qml
        qml/pages/EagRoutesPage.qml
        qml/pages/EagRouteDetailsPage.qml
        qml/pages/EagListenersPage.qml
        qml/pages/EkmKeyDetailsPage.qml
        qml/pages/EkmCertificatesPage.qml
        qml/pages/EkmCertificateDetailsPage.qml
        qml/components/SideNav.qml
        qml/components/NavButton.qml
        qml/components/SubNavButton.qml
        qml/components/StatCard.qml
        qml/components/StatGrid.qml
        qml/components/DetailField.qml
        qml/components/EditableText.qml
        qml/components/ImageViewer.qml
        qml/components/DataTable.qml
        qml/components/ClearButton.qml
        qml/components/DateFormat.qml
        qml/components/SizeFormat.qml
        qml/components/TextMatch.qml
        qml/components/TimeZonePicker.qml
        qml/components/TransferConnectDialog.qml
        qml/components/LogViewer.qml
        qml/components/Gauge.qml
        qml/components/LineChart.qml
        qml/components/AboutDialog.qml
        qml/components/AlertHistoryDialog.qml
        qml/components/ObjectTree.qml
        qml/components/FoldableTile.qml
        qml/components/ImportExportDialog.qml
        qml/components/CertificateImportDialog.qml
        qml/components/ChangeEmailDialog.qml
        qml/components/ChangePasswordDialog.qml
        qml/components/RenameUserDialog.qml
        qml/components/MessageAttributes.qml
        qml/components/SubscriptionFilterDialog.qml
        qml/components/ConnectionGraph.qml
        qml/components/ApplicationConnectionsDialog.qml
        qml/components/ApplicationGraph.qml
        qml/components/ApplicationGraphDialog.qml
        qml/components/Nav.qml
        qml/components/RouteEditDialog.qml
        qml/components/ServiceModuleTile.qml
        qml/components/Breadcrumb.qml
        qml/components/AlertRuleForm.qml
        qml/components/ResourceLimits.qml
        qml/components/Density.qml
        qml/components/MetricPicker.qml
        qml/components/RoleGrants.qml
        qml/components/ToggleSwitch.qml
        qml/components/SectionHeader.qml
        qml/components/ActivityRow.qml
        RESOURCES
        dist/branding/euclid-icon.svg
)

# Build against the Windows GUI subsystem rather than the console one. qt_add_executable() does
# NOT do this for you - it forwards to a plain add_executable() without WIN32 - so without this the
# linker produces a console application and Windows opens a CMD window behind the app every time it
# starts, including from the installer's shortcuts. Ignored on Linux and macOS.
#
# This also brings in Qt's entry point shim: Qt6::Core only pulls in Qt6::EntryPointPrivate (which
# provides WinMain and calls main) when WIN32_EXECUTABLE is set - see qtbase/src/corelib
# /CMakeLists.txt:1569-1581 - so the two have to be turned on together, and are.
set_target_properties(euclid-rui PROPERTIES WIN32_EXECUTABLE TRUE)

# The macOS half of the same omission: qt_add_executable() forwards to a plain add_executable() with
# no MACOSX_BUNDLE either, so the build produced a bare Mach-O and no euclid-rui.app at all. The
# release workflow wrapped that binary in a hand-made Contents/MacOS directory to have something to
# put in the DMG - a bundle with no Info.plist, which Launch Services will not open and which
# carries neither a version nor an identifier.
#
# Set here rather than worked around there, because everything that reads a bundle reads the plist
# CMake generates from these: the name in the menu bar, the version in "About", and the identifier
# codesign signs under.
if(APPLE)
    set_target_properties(euclid-rui PROPERTIES
            MACOSX_BUNDLE TRUE
            MACOSX_BUNDLE_BUNDLE_NAME "euclid-rui"
            # The same identifier the Windows installer packages under, so one application is one
            # name on both - see dist/win32/installer/packages/de.jensvogt.euclidrui.
            MACOSX_BUNDLE_GUI_IDENTIFIER "de.jensvogt.euclidrui"
            MACOSX_BUNDLE_BUNDLE_VERSION "${VERSION_STRING}"
            MACOSX_BUNDLE_SHORT_VERSION_STRING "${VERSION_STRING}")
endif()

# The icon and version metadata Windows reads off the executable itself. Compiled in rather than
# attached to the shortcuts, because that is where the shell looks: a .lnk with no icon of its own
# takes the one in the binary it points at, so this single resource covers Explorer, the taskbar,
# Alt-Tab and both shortcuts the installer creates. Without it Windows falls back to the generic
# "unknown application" icon, which is what an unadorned Qt executable gets.
if(WIN32)
    # Absolute, because the .rc is compiled from the build directory and rc.exe resolves a relative
    # resource path against the .rc file's own location rather than the source tree.
    set(ICON_FILE "${CMAKE_SOURCE_DIR}/dist/branding/euclid-rui.ico")
    configure_file("${CMAKE_SOURCE_DIR}/dist/win32/euclid-rui.rc.in"
            "${CMAKE_CURRENT_BINARY_DIR}/euclid-rui.rc" @ONLY)
    target_sources(euclid-rui PRIVATE "${CMAKE_CURRENT_BINARY_DIR}/euclid-rui.rc")

    # The Qt Installer Framework resolves the icons named in config.xml against the config
    # directory, so the same file is placed there rather than reached for with a relative path out
    # of the installer tree - which older binarycreator versions do not follow. Copied at configure
    # time alongside the generated config.xml, and gitignored for the same reason.
    configure_file("${ICON_FILE}"
            "${CMAKE_SOURCE_DIR}/dist/win32/installer/config/euclid-rui.ico" COPYONLY)
    # InstallerWindowIcon is the one icon IFW wants as a PNG rather than a platform icon, so it
    # cannot share the .ico above.
    configure_file("${CMAKE_SOURCE_DIR}/dist/branding/euclid-256.png"
            "${CMAKE_SOURCE_DIR}/dist/win32/installer/config/euclid-rui.png" COPYONLY)
endif()

# version.txt is already the single source of the version (release-please updates it, and the
# Windows installer templates are filled from it above); this hands the same string to the app so
# the window title cannot drift from what was shipped.
target_compile_definitions(euclid-rui PRIVATE APP_VERSION="${VERSION_STRING}" BUILD_DATE="${RELEASE_DATE}")

target_link_libraries(euclid-rui
        PRIVATE
        Qt6::Core
        Qt6::Gui
        Qt6::Network
        Qt6::Qml
        Qt6::Quick
        Qt6::QuickControls2
        Qt6::QuickDialogs2
        # The branding mark is an SVG, and a static build only gets the SVG image-format plugin
        # if the module is linked - without it every Image pointing at it renders nothing.
        Qt6::Svg
        # Live application logs over the gateway's WebSocket - client/LogStreamClient.cpp.
        Qt6::WebSockets
)

# The native Wayland platform plugin. A static Qt links xcb in by default but not this one, and
# without it the app runs on a Wayland desktop through XWayland - where the window frame, and the
# cursor over it, are drawn by the compositor's X11 frames client at a size the app cannot correct.
# Its shell integration (xdg-shell), title-bar decoration and EGL client buffer plugins are default
# plugins of their own and come along with Qt6::Gui. Only when the Qt in use was built with it.
if(UNIX AND NOT APPLE AND TARGET Qt6::QWaylandIntegrationPlugin)
    qt_import_plugins(euclid-rui INCLUDE Qt6::QWaylandIntegrationPlugin)
endif()

# SFTP for the ETS "Connect" dialog (client/TransferClient.cpp). libssh, fetched and built static
# with the app rather than looked for on the system, so the three release builds link the same
# library the same way and nothing extra has to be installed to run the result. Its crypto is
# OpenSSL's libcrypto - the static Qt does not link OpenSSL itself (it loads it at run time), so
# there is no second copy to clash with.
#
# Optional: without OpenSSL, or with EUCLID_RUI_SFTP=OFF, the app builds without SFTP and the
# dialog says so; FTP needs nothing and is always there.
option(EUCLID_RUI_SFTP "Build the SFTP client (libssh) into the RUI" ON)
set(EUCLID_RUI_SFTP_STATUS "off - EUCLID_RUI_SFTP=OFF")
if(EUCLID_RUI_SFTP)
    # Which of the two builds this is. A release build links the static Qt and ships an installer
    # that must stand on its own; a developer build links the ordinary shared Qt and ships
    # nothing. They want opposite things from OpenSSL and from the MSVC runtime, and treating a
    # developer build as though it were a release one is what left this machine without SFTP: it
    # went looking for a static /MT libcrypto, found none, and quietly built the feature out.
    #
    # Asked of Qt6::Core rather than of a Qt variable, because the target's own type is the thing
    # that actually decides how this app links.
    get_target_property(_euclid_qt_core_type Qt6::Core TYPE)
    set(EUCLID_RUI_STATIC_BUILD FALSE)
    if(_euclid_qt_core_type STREQUAL "STATIC_LIBRARY")
        set(EUCLID_RUI_STATIC_BUILD TRUE)
    endif()

    if(EUCLID_RUI_STATIC_BUILD)
        # Static libcrypto, like the rest of a release build: the installers then carry no OpenSSL
        # of their own and depend on none on the target machine - a .deb built on one Ubuntu would
        # otherwise ask for that release's libssl. On Windows also the static runtime (/MT), which
        # is what the static Qt is built against.
        set(OPENSSL_USE_STATIC_LIBS TRUE)
        if(MSVC)
            set(OPENSSL_MSVC_STATIC_RT TRUE)
        endif()
    endif()
    # A developer build takes OpenSSL however it comes, and deliberately says nothing about it: it
    # links the shared Qt and the default runtime, and a static /MT libcrypto is the one kind that
    # cannot go into that. Nothing is shipped from such a build, so there is nothing for it to be
    # self-contained for.

    # Where to look when nobody said. The release workflow passes -DOPENSSL_ROOT_DIR, and Linux
    # and macOS have OpenSSL where find_package already looks; Windows has no such place, so the
    # usual ones are tried rather than giving up and building a different application. Hints only
    # - an OPENSSL_ROOT_DIR given on the command line or already in the cache still wins.
    if(WIN32 AND NOT OPENSSL_ROOT_DIR)
        # The triplet that matches how this build links comes first: a static build cannot use the
        # dynamic one, and a developer build cannot use the /MT static one.
        if(EUCLID_RUI_STATIC_BUILD)
            set(_euclid_openssl_triplets "x64-windows-static" "x64-windows")
        else()
            set(_euclid_openssl_triplets "x64-windows" "x64-windows-static-md")
        endif()

        set(_euclid_openssl_roots)
        foreach(_vcpkg IN ITEMS "$ENV{VCPKG_INSTALLATION_ROOT}" "$ENV{VCPKG_ROOT}" "C:/vcpkg")
            if(_vcpkg)
                foreach(_triplet IN LISTS _euclid_openssl_triplets)
                    list(APPEND _euclid_openssl_roots "${_vcpkg}/installed/${_triplet}")
                endforeach()
            endif()
        endforeach()
        # What the Windows installer from openssl.org and Qt's own optional OpenSSL component lay
        # down, for a machine with no vcpkg at all.
        list(APPEND _euclid_openssl_roots "C:/Program Files/OpenSSL-Win64" "$ENV{QTDIR}/../../Tools/OpenSSLv3/Win_x64")

        foreach(_root IN LISTS _euclid_openssl_roots)
            if(EXISTS "${_root}/include/openssl/ssl.h")
                set(OPENSSL_ROOT_DIR "${_root}")
                message(STATUS "OpenSSL: no OPENSSL_ROOT_DIR given, using ${_root}")
                break()
            endif()
        endforeach()
    endif()

    find_package(OpenSSL)
    if(OpenSSL_FOUND)
        include(FetchContent)
        set(BUILD_SHARED_LIBS OFF)
        set(WITH_EXAMPLES OFF CACHE BOOL "" FORCE)
        set(UNIT_TESTING OFF CACHE BOOL "" FORCE)
        set(CLIENT_TESTING OFF CACHE BOOL "" FORCE)
        set(SERVER_TESTING OFF CACHE BOOL "" FORCE)
        set(WITH_SERVER OFF CACHE BOOL "" FORCE)
        set(WITH_GSSAPI OFF CACHE BOOL "" FORCE)
        set(WITH_ZLIB OFF CACHE BOOL "" FORCE)
        set(WITH_PCAP OFF CACHE BOOL "" FORCE)
        set(WITH_NACL OFF CACHE BOOL "" FORCE)
        set(WITH_GCRYPT OFF CACHE BOOL "" FORCE)
        set(WITH_MBEDTLS OFF CACHE BOOL "" FORCE)
        set(WITH_SYMBOL_VERSIONING OFF CACHE BOOL "" FORCE)
        set(WITH_EXEC OFF CACHE BOOL "" FORCE)
        set(GLOBAL_CLIENT_CONFIG "" CACHE STRING "" FORCE)
        set(GLOBAL_BIND_CONFIG "" CACHE STRING "" FORCE)
        FetchContent_Declare(libssh
                URL https://www.libssh.org/files/0.11/libssh-0.11.5.tar.xz
                URL_HASH SHA256=6898ba9dd836d618b71dc7a4bb786a502c173cef5cafbf20fe5e0567ba4ea30c
                DOWNLOAD_EXTRACT_TIMESTAMP TRUE
                EXCLUDE_FROM_ALL)
        if(MSVC)
            # libssh has to be built against the same runtime as the app it is linked into, and
            # which one that is depends on the build. A release build is /MT, like the static Qt;
            # a developer build is /MD, which is what CMake would pick anyway and is stated here
            # so it cannot drift. Getting it wrong fails at the link: a /MD libssh in a /MT app
            # cannot resolve __imp_strdup, __imp__stricmp and the rest, and a /MT libssh in a /MD
            # app brings a second copy of the runtime with it.
            #
            # libssh declares CMake 3.14, older than the policy (CMP0091) that lets
            # CMAKE_MSVC_RUNTIME_LIBRARY decide - so the policy's default is set here, and its own
            # directory picks it up.
            set(CMAKE_POLICY_DEFAULT_CMP0091 NEW)
            if(EUCLID_RUI_STATIC_BUILD)
                set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
            else()
                set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>DLL")
            endif()
        endif()
        FetchContent_MakeAvailable(libssh)
        # Third-party C, built as it is shipped. qt_standard_project_setup() turns AUTOMOC on for
        # every target, this one included, and the empty mocs_compilation.cpp that produces is then
        # compiled as C++ with libssh's C-only warning flags - a page of cc1plus noise for a library
        # with no Qt in it. And libssh's own legacy layer calls its own deprecated API; those
        # warnings are libssh's to fix, not ours to read on every clean build.
        set_target_properties(ssh PROPERTIES AUTOMOC OFF AUTOUIC OFF AUTORCC OFF)
        target_compile_options(ssh PRIVATE $<IF:$<C_COMPILER_ID:MSVC>,/w,-w>)
        target_link_libraries(euclid-rui PRIVATE ssh OpenSSL::Crypto)
        target_include_directories(euclid-rui PRIVATE "${libssh_SOURCE_DIR}/include" "${libssh_BINARY_DIR}/include")
        target_compile_definitions(euclid-rui PRIVATE EUCLID_RUI_HAVE_SFTP LIBSSH_STATIC=1)
        if(WIN32)
            # What a static libssh and libcrypto need from Windows itself.
            target_link_libraries(euclid-rui PRIVATE ws2_32 crypt32 iphlpapi advapi32 user32 bcrypt)
        endif()
        set(EUCLID_RUI_SFTP_STATUS "on - libssh 0.11.5, OpenSSL ${OPENSSL_VERSION}")
    else()
        set(EUCLID_RUI_SFTP_STATUS "off - no OpenSSL found")
        message(WARNING
                "OpenSSL not found - building the RUI without its SFTP client. The ETS Connect "
                "dialog will offer FTP only and say so for SFTP. Install OpenSSL and configure "
                "again, or pass -DOPENSSL_ROOT_DIR=<prefix>; -DEUCLID_RUI_SFTP=OFF silences this.")
    endif()
endif()

# Last word on the one feature that can be absent from an otherwise complete build. The warning
# above scrolls past in a normal configure, and the first anyone knew of it being off was the
# Connect dialog saying so at run time - by which point the build is long finished.
message(STATUS "euclid-rui: SFTP client ${EUCLID_RUI_SFTP_STATUS}")
