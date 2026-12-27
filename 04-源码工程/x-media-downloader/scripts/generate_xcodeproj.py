#!/usr/bin/env python3
"""Generate XMediaDownloader.xcodeproj/project.pbxproj and shared scheme.

Classic deterministic pbxproj (objectVersion 56), compatible with Xcode 16/27.
No external Ruby/xcodeproj dependency required.
"""
from __future__ import annotations

import hashlib
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
IOS_DIR = ROOT / "apps" / "ios"
PROJ_DIR = IOS_DIR / "XMediaDownloader.xcodeproj"
APP_SRC = IOS_DIR / "XMediaDownloader"
TEST_SRC = IOS_DIR / "XMediaDownloaderTests"
VENDOR_FRAMEWORK = IOS_DIR / "Vendor" / "MobileVLCKit.xcframework"

BUNDLE_ID = "com.personal.xdlbrowser"
DEPLOYMENT_TARGET = "16.0"


def uid(key: str) -> str:
    return hashlib.md5(key.encode("utf-8")).hexdigest()[:24].upper()


def plist_quote(s: str) -> str:
    esc = s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
    return f'"{esc}"'


class PBX:
    def __init__(self):
        self.sections: dict[str, list[str]] = {}
        self.objects: dict[str, tuple[str, str, str]] = {}  # id -> (section, body, comment)
        self.order: list[str] = []

    def add(self, ident: str, isa: str, comment: str, body: str):
        assert ident not in self.objects, f"Duplicate ID {ident} ({comment})"
        self.objects[ident] = (isa, body, comment)
        self.order.append(ident)

    def render(self) -> str:
        # Group by ISA sections in canonical order
        section_order = [
            "PBXBuildFile", "PBXCopyFilesBuildPhase", "PBXFileReference", "PBXFrameworksBuildPhase",
            "PBXGroup", "PBXNativeTarget", "PBXProject", "PBXResourcesBuildPhase", "PBXSourcesBuildPhase",
            "PBXTargetDependency", "PBXContainerItemProxy", "XCBuildConfiguration", "XCConfigurationList",
        ]
        by_isa: dict[str, list[tuple[str, str, str]]] = {s: [] for s in section_order}
        for ident in self.order:
            isa, body, comment = self.objects[ident]
            by_isa.setdefault(isa, []).append((ident, body, comment))

        out = [
            "// !$*UTF8*$!",
            "{",
            "\tarchiveVersion = 1;",
            "\tclasses = {",
            "\t};",
            "\tobjectVersion = 56;",
            "\tobjects = {",
        ]
        for sec in by_isa:
            items = by_isa[sec]
            if not items:
                continue
            out.append(f"\n/* Begin {sec} section */")
            for ident, body, comment in items:
                cmt = f" /* {comment} */" if comment else ""
                out.append(f"\t\t{ident}{cmt} = {{")
                for line in body.strip("\n").splitlines():
                    out.append("\t\t\t" + line)
                out.append("\t\t};")
            out.append(f"/* End {sec} section */")
        out.extend(["\t};", "\trootObject = " + self.project_id + " /* Project object */;", "}"])
        return "\n".join(out) + "\n"


pbx = PBX()

# --- Collect source files ---
app_swift_files = sorted(APP_SRC.rglob("*.swift"), key=lambda p: str(p.relative_to(IOS_DIR)))
test_swift_files = sorted(TEST_SRC.glob("*.swift"), key=lambda p: str(p.relative_to(IOS_DIR)))
js_files = sorted((APP_SRC / "Web" / "Resources" / "Scripts").glob("*.js"))
license_txt_files = sorted((APP_SRC / "Resources").glob("*.txt"))
ddl_file = APP_SRC / "Resources" / "db-schema-v1.sql"
assets_file = APP_SRC / "Resources" / "Assets.xcassets"
fixture_files = sorted(TEST_SRC.glob("Fixtures/*"))

# File references map path -> id
fileref_ids: dict[Path, str] = {}
group_children: dict[Path, list[str]] = {IOS_DIR: []}
group_parent: dict[Path, Path] = {}

def ensure_group(dir_path: Path) -> str:
    gid = uid("group:" + str(dir_path.relative_to(IOS_DIR)))
    group_children.setdefault(dir_path, [])
    group_parent[dir_path] = dir_path.parent
    group_children.setdefault(dir_path.parent, []).append((gid, dir_path.name, "group"))
    return gid


def ensure_fileref(fpath: Path, file_type: str, source_tree: str = "<group>") -> str:
    fid = uid("file:" + str(fpath))
    fileref_ids[fpath] = fid
    parent = fpath.parent
    group_children.setdefault(parent, [])
    group_children[parent].append((fid, fpath.name, "file"))
    group_parent[parent] = parent.parent
    ftype = file_type
    body = f"\t\tisa = PBXFileReference;\n\t\tlastKnownFileType = {ftype};\n\t\tpath = {plist_quote(fpath.name)};\n\t\tsourceTree = {source_tree};\n"
    # Xcode puts sourceTree before path conventionally; order inside dict irrelevant
    body = (
        f"\t\tisa = PBXFileReference;\n"
        f"\t\tlastKnownFileType = {ftype};\n"
        f"\t\tpath = {plist_quote(fpath.name)};\n"
        f"\t\tsourceTree = {source_tree};\n"
    )
    pbx.add(fid, "PBXFileReference", fpath.name, body)
    return fid


# Register all source & resource file references
for f in app_swift_files + test_swift_files:
    ensure_fileref(f, "sourcecode.swift")

js_filerefs = [ensure_fileref(f, "sourcecode.javascript") for f in js_files]
lic_filerefs = [ensure_fileref(f, "text") for f in license_txt_files]
ddl_fileref = ensure_fileref(ddl_file, "text")
assets_fileref = ensure_fileref(assets_file, "folder.assetcatalog")
fixture_filerefs = []
for f in fixture_files:
    ftype = "text.json" if f.suffix == ".json" else "text"
    fixture_filerefs.append(ensure_fileref(f, ftype))

# Info.plist fileref (not in build resources)
ensure_fileref(APP_SRC / "Info.plist", "text.plist.xml")

# libsqlite3.tbd
sqlite_ref_id = uid("file:sqlite3")
pbx.add(sqlite_ref_id, "PBXFileReference", "libsqlite3.tbd",
        "\t\tisa = PBXFileReference;\n\t\tlastKnownFileType = archive.ar;\n\t\tname = libsqlite3.tbd;\n\t\tpath = usr/lib/libsqlite3.tbd;\n\t\tsourceTree = SDKROOT;\n")

# MobileVLCKit.xcframework fileref
mvlc_ref_id = uid("file:mvlc_xcframework")
pbx.add(mvlc_ref_id, "PBXFileReference", "MobileVLCKit.xcframework",
        "\t\tisa = PBXFileReference;\n\t\tlastKnownFileType = wrapper.xcframework;\n\t\tname = MobileVLCKit.xcframework;\n\t\tpath = Vendor/MobileVLCKit.xcframework;\n\t\tsourceTree = SOURCE_ROOT;\n")

# Products file references
app_prod_id = uid("file:XMediaDownloader.app")
test_prod_id = uid("file:XMediaDownloaderTests.xctest")
pbx.add(app_prod_id, "PBXFileReference", "XMediaDownloader.app",
        "\t\tisa = PBXFileReference;\n\t\texplicitFileType = wrapper.application;\n\t\tincludeInIndex = 0;\n\t\tpath = XMediaDownloader.app;\n\t\tsourceTree = BUILT_PRODUCTS_DIR;\n")
pbx.add(test_prod_id, "PBXFileReference", "XMediaDownloaderTests.xctest",
        "\t\tisa = PBXFileReference;\n\t\texplicitFileType = wrapper.cfbundle;\n\t\tincludeInIndex = 0;\n\t\tpath = XMediaDownloaderTests.xctest;\n\t\tsourceTree = BUILT_PRODUCTS_DIR;\n")

# --- Build files (sources, frameworks, resources) ---
app_src_build_ids = []
for f in app_swift_files:
    b_id = uid("bf:" + str(f))
    pbx.add(b_id, "PBXBuildFile", f"{f.name} in Sources", f"\t\tisa = PBXBuildFile;\n\t\tfileRef = {fileref_ids[f]} /* {f.name} */;\n")
    app_src_build_ids.append(b_id)

test_src_build_ids = []
for f in test_swift_files:
    b_id = uid("bft:" + str(f))
    pbx.add(b_id, "PBXBuildFile", f"{f.name} in Sources", f"\t\tisa = PBXBuildFile;\n\t\tfileRef = {fileref_ids[f]} /* {f.name} */;\n")
    test_src_build_ids.append(b_id)

# Frameworks build files
mvlc_link_bf = uid("bf:mvlc_link")
mvlc_embed_bf = uid("bf:mvlc_embed")
sqlite_link_bf = uid("bf:sqlite_link")
pbx.add(mvlc_link_bf, "PBXBuildFile", "MobileVLCKit.xcframework in Frameworks",
        f"\t\tisa = PBXBuildFile;\n\t\tfileRef = {mvlc_ref_id} /* MobileVLCKit.xcframework */;\n")
pbx.add(mvlc_embed_bf, "PBXBuildFile", "MobileVLCKit.xcframework in Embed Frameworks",
        f"\t\tisa = PBXBuildFile;\n\t\tfileRef = {mvlc_ref_id} /* MobileVLCKit.xcframework */;\n\t\tsettings = {{ATTRIBUTES = (CodeSignOnCopy, RemoveHeadersOnCopy, );}};\n")
pbx.add(sqlite_link_bf, "PBXBuildFile", "libsqlite3.tbd in Frameworks",
        f"\t\tisa = PBXBuildFile;\n\t\tfileRef = {sqlite_ref_id} /* libsqlite3.tbd */;\n")

# Resources build files
res_app_bf_ids = []
for r, cmt in [(assets_fileref, "Assets.xcassets"), (ddl_fileref, "db-schema-v1.sql")] + list(zip(js_filerefs, [f.name for f in js_files])) + list(zip(lic_filerefs, [f.name for f in license_txt_files])):
    b_id = uid("resbf:" + r)
    pbx.add(b_id, "PBXBuildFile", f"{cmt} in Resources", f"\t\tisa = PBXBuildFile;\n\t\tfileRef = {r} /* {cmt} */;\n")
    res_app_bf_ids.append(b_id)

res_test_bf_ids = []
for b_fid, f in zip(fixture_filerefs, fixture_files):
    b_id = uid("restestbf:" + str(b_fid))
    pbx.add(b_id, "PBXBuildFile", f"{f.name} in Resources", f"\t\tisa = PBXBuildFile;\n\t\tfileRef = {b_fid} /* {f.name} */;\n")
    res_test_bf_ids.append(b_id)

# --- Build Phases ---
app_sources_id = uid("phase:app_sources")
app_frameworks_id = uid("phase:app_frameworks")
app_resources_id = uid("phase:app_resources")
app_embed_id = uid("phase:app_embed")

test_sources_id = uid("phase:test_sources")
test_frameworks_id = uid("phase:test_frameworks")
test_resources_id = uid("phase:test_resources")


def list_body(key: str, ids: list[tuple[str, str]]) -> str:
    if not ids:
        return f"\t\t{key} = (\n\t\t);"
    lines = [f"\t\t{key} = ("]
    for i, c in ids:
        cmt = f" /* {c} */"
        lines.append(f"\t\t\t{i}{cmt},")
    lines.append("\t\t);")
    return "\n".join(lines)


pbx.add(app_sources_id, "PBXSourcesBuildPhase", "Sources",
        "\t\tisa = PBXSourcesBuildPhase;\n\t\tbuildActionMask = 2147483647;\n\t\tfiles = (\n" +
        "".join(f"\t\t\t{b} /* in Sources */,\n" for b in app_src_build_ids) + "\t\t);\n\t\trunOnlyForDeploymentPostprocessing = 0;\n")

pbx.add(app_frameworks_id, "PBXFrameworksBuildPhase", "Frameworks",
        f"\t\tisa = PBXFrameworksBuildPhase;\n\t\tbuildActionMask = 2147483647;\n\t\tfiles = (\n\t\t\t{mvlc_link_bf} /* MobileVLCKit.xcframework in Frameworks */,\n\t\t\t{sqlite_link_bf} /* libsqlite3.tbd in Frameworks */,\n\t\t);\n\t\trunOnlyForDeploymentPostprocessing = 0;\n")

pbx.add(app_resources_id, "PBXResourcesBuildPhase", "Resources",
        "\t\tisa = PBXResourcesBuildPhase;\n\t\tbuildActionMask = 2147483647;\n\t\tfiles = (\n" +
        "".join(f"\t\t\t{b} /* in Resources */,\n" for b in res_app_bf_ids) + "\t\t);\n\t\trunOnlyForDeploymentPostprocessing = 0;\n")

pbx.add(app_embed_id, "PBXCopyFilesBuildPhase", "Embed Frameworks",
        f"""\t\tisa = PBXCopyFilesBuildPhase;
\t\tbuildActionMask = 2147483647;
\t\tdstPath = "";
\t\tdstSubfolderSpec = 10;
\t\tfiles = (
\t\t\t{mvlc_embed_bf} /* MobileVLCKit.xcframework in Embed Frameworks */,
\t\t);
\t\tname = "Embed Frameworks";
\t\trunOnlyForDeploymentPostprocessing = 0;""")

pbx.add(test_sources_id, "PBXSourcesBuildPhase", "Sources",
        "\t\tisa = PBXSourcesBuildPhase;\n\t\tbuildActionMask = 2147483647;\n\t\tfiles = (\n" +
        "".join(f"\t\t\t{b} /* in Sources */,\n" for b in test_src_build_ids) + "\t\t);\n\t\trunOnlyForDeploymentPostprocessing = 0;\n")

pbx.add(test_frameworks_id, "PBXFrameworksBuildPhase", "Frameworks",
        "\t\tisa = PBXFrameworksBuildPhase;\n\t\tbuildActionMask = 2147483647;\n\t\tfiles = (\n\t\t);\n\t\trunOnlyForDeploymentPostprocessing = 0;\n")

pbx.add(test_resources_id, "PBXResourcesBuildPhase", "Resources",
        "\t\tisa = PBXResourcesBuildPhase;\n\t\tbuildActionMask = 2147483647;\n\t\tfiles = (\n" +
        "".join(f"\t\t\t{b} /* in Resources */,\n" for b in res_test_bf_ids) + "\t\t);\n\t\trunOnlyForDeploymentPostprocessing = 0;\n")

# --- Groups ---
# Build folder tree explicitly
all_dirs = set()
for f in app_swift_files:
    rel = f.parent
    while rel != IOS_DIR and IOS_DIR in rel.parents:
        all_dirs.add(rel)
        rel = rel.parent
all_dirs.add(APP_SRC)
for f in js_files + license_txt_files + [ddl_file, assets_file, APP_SRC / "Info.plist"]:
    rel = f.parent
    while rel != IOS_DIR and IOS_DIR in rel.parents:
        all_dirs.add(rel)
        rel = rel.parent
all_dirs.add(APP_SRC / "Resources")
all_dirs.add(APP_SRC / "Web" / "Resources" / "Scripts")
all_dirs.add(APP_SRC / "Web" / "Resources")
all_dirs.add(APP_SRC / "Web")

for f in test_swift_files + fixture_files:
    rel = f.parent
    while rel != IOS_DIR and IOS_DIR in rel.parents:
        all_dirs.add(rel)
        rel = rel.parent
all_dirs.add(TEST_SRC)

group_map: dict[Path, str] = {}
for d in sorted(all_dirs, key=lambda p: len(str(p))):
    if d not in group_map:
        gid = uid("group:" + str(d.relative_to(IOS_DIR)))
        group_map[d] = gid

# Collect child ids per group
children_by_group: dict[str, list[tuple[str, str]]] = {g: [] for g in group_map.values()}

# Add filerefs to their parent group
for fpath, fid in fileref_ids.items():
    pgid = group_map[fpath.parent]
    children_by_group[pgid].append((fid, fpath.name))

# Add subgroups
root_subgroups: list[tuple[str, str]] = []
for d, gid in group_map.items():
    parent = d.parent
    if parent in group_map:
        children_by_group[group_map[parent]].append((gid, d.name))
    else:
        root_subgroups.append((gid, d.name))

# Add special groups: Vendor, Products, Frameworks
vendor_group_id = uid("group:Vendor")
frameworks_group_id = uid("group:Frameworks")
products_group_id = uid("group:Products")
main_group_id = uid("group:ROOT")

pbx.add(vendor_group_id, "PBXGroup", "Vendor",
        "\t\tisa = PBXGroup;\n\t\tchildren = (\n\t\t\t" + mvlc_ref_id + " /* MobileVLCKit.xcframework */,\n\t\t);\n\t\tpath = Vendor;\n\t\tsourceTree = \"<group>\";")
pbx.add(frameworks_group_id, "PBXGroup", "Frameworks",
        "\t\tisa = PBXGroup;\n\t\tchildren = (\n\t\t\t" + sqlite_ref_id + " /* libsqlite3.tbd */,\n\t\t);\n\t\tname = Frameworks;\n\t\tsourceTree = \"<group>\";")
pbx.add(products_group_id, "PBXGroup", "Products",
        f"\t\tisa = PBXGroup;\n\t\tchildren = (\n\t\t\t{app_prod_id} /* XMediaDownloader.app */,\n\t\t\t{test_prod_id} /* XMediaDownloaderTests.xctest */,\n\t\t);\n\t\tname = Products;\n\t\tsourceTree = \"<group>\";")

for d, gid in group_map.items():
    ch = children_by_group[gid]
    body = "\t\tisa = PBXGroup;\n\t\tchildren = (\n" + "".join(f"\t\t\t{i} /* {c} */,\n" for i, c in ch) + f"\t\t);\n\t\tpath = {plist_quote(d.name)};\n\t\tsourceTree = \"<group>\";\n"
    pbx.add(gid, "PBXGroup", d.name, body)

pbx.add(main_group_id, "PBXGroup", "", 
        f"\t\tisa = PBXGroup;\n\t\tchildren = (\n" + "".join(f"\t\t\t{i} /* {c} */,\n" for i, c in root_subgroups) + f"\t\t\t{vendor_group_id} /* Vendor */,\n\t\t\t{frameworks_group_id} /* Frameworks */,\n\t\t\t{products_group_id} /* Products */,\n\t\t);\n\t\tsourceTree = \"<group>\";")

# --- Targets ---
app_target_id = uid("target:app")
test_target_id = uid("target:tests")
project_id = uid("project:ROOT")
pbx.project_id = project_id

app_cfg_list_id = uid("cfglist:app")
test_cfg_list_id = uid("cfglist:test")
proj_cfg_list_id = uid("cfglist:proj")

# Target dependency + container proxy
proxy_id = uid("proxy:test_app")
pbx.add(proxy_id, "PBXContainerItemProxy", "PBXContainerItemProxy",
        f"\t\tisa = PBXContainerItemProxy;\n\t\tcontainerPortal = {project_id} /* Project object */;\n\t\tproxyType = 1;\n\t\tremoteGlobalIDString = {app_target_id};\n\t\tremoteInfo = XMediaDownloader;")

dep_id = uid("dep:test_app")
pbx.add(dep_id, "PBXTargetDependency", "PBXTargetDependency",
        f"\t\tisa = PBXTargetDependency;\n\t\ttarget = {app_target_id} /* XMediaDownloader */;\n\t\ttargetProxy = {proxy_id} /* PBXContainerItemProxy */;")

pbx.add(app_target_id, "PBXNativeTarget", "XMediaDownloader",
        f"""\t\tisa = PBXNativeTarget;
\t\tbuildConfigurationList = {app_cfg_list_id} /* Build configuration list for PBXNativeTarget "XMediaDownloader" */;
\t\tbuildPhases = (
\t\t\t{app_sources_id} /* Sources */,
\t\t\t{app_frameworks_id} /* Frameworks */,
\t\t\t{app_resources_id} /* Resources */,
\t\t\t{app_embed_id} /* Embed Frameworks */,
\t\t);
\t\tbuildRules = (
\t\t);
\t\tdependencies = (
\t\t);
\t\tname = XMediaDownloader;
\t\tproductName = XMediaDownloader;
\t\tproductReference = {app_prod_id} /* XMediaDownloader.app */;
\t\tproductType = "com.apple.product-type.application";""")

pbx.add(test_target_id, "PBXNativeTarget", "XMediaDownloaderTests",
        f"""\t\tisa = PBXNativeTarget;
\t\tbuildConfigurationList = {test_cfg_list_id} /* Build configuration list for PBXNativeTarget "XMediaDownloaderTests" */;
\t\tbuildPhases = (
\t\t\t{test_sources_id} /* Sources */,
\t\t\t{test_frameworks_id} /* Frameworks */,
\t\t\t{test_resources_id} /* Resources */,
\t\t);
\t\tbuildRules = (
\t\t);
\t\tdependencies = (
\t\t\t{dep_id} /* PBXTargetDependency */,
\t\t);
\t\tname = XMediaDownloaderTests;
\t\tproductName = XMediaDownloaderTests;
\t\tproductReference = {test_prod_id} /* XMediaDownloaderTests.xctest */;
\t\tproductType = "com.apple.product-type.bundle.unit-test";""")

pbx.add(project_id, "PBXProject", "Project object",
        f"""\t\tisa = PBXProject;
\t\tattributes = {{
\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\tLastSwiftUpdateCheck = 1620;
\t\t\tLastUpgradeCheck = 1620;
\t\t\tTargetAttributes = {{
\t\t\t\t{app_target_id} = {{
\t\t\t\t\tCreatedOnToolsVersion = 16.2;
\t\t\t\t}};
\t\t\t\t{test_target_id} = {{
\t\t\t\t\tCreatedOnToolsVersion = 16.2;
\t\t\t\t\tTestTargetID = {app_target_id};
\t\t\t\t}};
\t\t\t}};
\t\t}};
\t\tbuildConfigurationList = {proj_cfg_list_id} /* Build configuration list for PBXProject "XMediaDownloader" */;
\t\tcompatibilityVersion = "Xcode 14.0";
\t\tdevelopmentRegion = en;
\t\thasScannedForEncodings = 0;
\t\tknownRegions = (
\t\t\ten,
\t\t\tBase,
\t\t\t"zh-Hans",
\t\t);
\t\tmainGroup = {main_group_id};
\t\tproductRefGroup = {products_group_id} /* Products */;
\t\tprojectDirPath = "";
\t\tprojectRoot = "";
\t\ttargets = (
\t\t\t{app_target_id} /* XMediaDownloader */,
\t\t\t{test_target_id} /* XMediaDownloaderTests */,
\t\t);""")


# --- Build Configurations ---
def make_cfg(ident: str, comment: str, settings: dict, base_configuration_ref: str | None = None) -> str:
    lines = ["\t\tisa = XCBuildConfiguration;", "\t\tbuildSettings = {"]
    for k, v in settings.items():
        if isinstance(v, list):
            lines.append(f"\t\t\t{k} = (")
            for item in v:
                lines.append(f"\t\t\t\t{plist_quote(str(item))},")
            lines.append("\t\t\t);")
        else:
            sv = str(v)
            lines.append(f"\t\t\t{k} = {plist_quote(sv)};")
    lines.append("\t\t};")
    if base_configuration_ref:
        lines.append(f"\t\tbaseConfigurationReference = {base_configuration_ref};")
    lines.append("\t\tname = " + comment + ";")
    body = "\n".join(lines)
    pbx.add(ident, "XCBuildConfiguration", comment, body)
    return ident


common_project = {
    "ALWAYS_SEARCH_USER_PATHS": "NO",
    "CLANG_ANALYZER_NONNULL": "YES",
    "CLANG_CXX_LANGUAGE_STANDARD": "gnu++20",
    "CLANG_ENABLE_MODULES": "YES",
    "CLANG_ENABLE_OBJC_ARC": "YES",
    "CLANG_ENABLE_OBJC_WEAK": "YES",
    "COPY_PHASE_STRIP": "NO",
    "ENABLE_STRICT_OBJC_MSGSEND": "YES",
    "ENABLE_TESTABILITY": "YES",
    "GCC_C_LANGUAGE_STANDARD": "gnu17",
    "GCC_NO_COMMON_BLOCKS": "YES",
    "IPHONEOS_DEPLOYMENT_TARGET": DEPLOYMENT_TARGET,
    "SDKROOT": "iphoneos",
    "SWIFT_VERSION": "5.0",
}
common_debug = {
    **common_project,
    "DEBUG_INFORMATION_FORMAT": "dwarf",
    "ENABLE_NS_ASSERTIONS": "YES",
    "GCC_OPTIMIZATION_LEVEL": "0",
    "GCC_PREPROCESSOR_DEFINITIONS": ["$(inherited)", "DEBUG=1"],
    "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE",
    "ONLY_ACTIVE_ARCH": "YES",
    "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG",
    "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
}
common_release = {
    **common_project,
    "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
    "ENABLE_NS_ASSERTIONS": "NO",
    "SWIFT_COMPILATION_MODE": "wholemodule",
    "VALIDATE_PRODUCT": "YES",
}
app_base = {
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
    "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
    "CODE_SIGN_STYLE": "Automatic",
    "CURRENT_PROJECT_VERSION": "1",
    "ENABLE_DEBUG_DYLIB": "NO",
    "ENABLE_PREVIEWS": "YES",
    "FRAMEWORK_SEARCH_PATHS": ["$(inherited)", "$(PROJECT_DIR)/Vendor"],
    "GENERATE_INFOPLIST_FILE": "NO",
    "INFOPLIST_FILE": "XMediaDownloader/Info.plist",
    "IPHONEOS_DEPLOYMENT_TARGET": DEPLOYMENT_TARGET,
    "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
    "MARKETING_VERSION": "1.0.0",
    "OTHER_SWIFT_FLAGS": ["$(inherited)", "-Xfrontend", "-disable-sandbox"],
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID,
    "PRODUCT_NAME": "$(TARGET_NAME)",
    "SWIFT_EMIT_LOC_STRINGS": "YES",
    "SWIFT_VERSION": "5.0",
    "TARGETED_DEVICE_FAMILY": "1,2",
}
test_base = {
    "BUNDLE_LOADER": "$(TEST_HOST)",
    "CODE_SIGN_STYLE": "Automatic",
    "CURRENT_PROJECT_VERSION": "1",
    "GENERATE_INFOPLIST_FILE": "YES",
    "IPHONEOS_DEPLOYMENT_TARGET": DEPLOYMENT_TARGET,
    "MARKETING_VERSION": "1.0.0",
    "OTHER_SWIFT_FLAGS": ["$(inherited)", "-Xfrontend", "-disable-sandbox"],
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID + ".tests",
    "PRODUCT_NAME": "$(TARGET_NAME)",
    "SWIFT_VERSION": "5.0",
    "TARGETED_DEVICE_FAMILY": "1,2",
    "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/XMediaDownloader.app/XMediaDownloader",
}

proj_debug = make_cfg(uid("cfg:proj_debug"), "Debug", common_debug)
proj_release = make_cfg(uid("cfg:proj_release"), "Release", common_release)
app_debug = make_cfg(uid("cfg:app_debug"), "Debug", {**app_base, "SWIFT_OPTIMIZATION_LEVEL": "-Onone", "DEBUG_INFORMATION_FORMAT": "dwarf", "ONLY_ACTIVE_ARCH": "YES"})
app_release = make_cfg(uid("cfg:app_release"), "Release", {**app_base, "SWIFT_COMPILATION_MODE": "wholemodule", "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym"})
test_debug = make_cfg(uid("cfg:test_debug"), "Debug", {**test_base, "SWIFT_OPTIMIZATION_LEVEL": "-Onone", "DEBUG_INFORMATION_FORMAT": "dwarf", "ONLY_ACTIVE_ARCH": "YES", "BUNDLE_LOADER": "$(TEST_HOST)"})
test_release = make_cfg(uid("cfg:test_release"), "Release", {**test_base, "SWIFT_COMPILATION_MODE": "wholemodule", "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym"})


def make_cfg_list(ident: str, comment: str, debug_id: str, release_id: str) -> str:
    body = f"""\t\tisa = XCConfigurationList;
\t\tbuildConfigurations = (
\t\t\t{debug_id} /* Debug */,
\t\t\t{release_id} /* Release */,
\t\t);
\t\tdefaultConfigurationIsVisible = 0;
\t\tdefaultConfigurationName = Release;"""
    pbx.add(ident, "XCConfigurationList", comment, body)
    return ident


make_cfg_list(proj_cfg_list_id, 'Build configuration list for PBXProject "XMediaDownloader"', proj_debug, proj_release)
make_cfg_list(app_cfg_list_id, 'Build configuration list for PBXNativeTarget "XMediaDownloader"', app_debug, app_release)
make_cfg_list(test_cfg_list_id, 'Build configuration list for PBXNativeTarget "XMediaDownloaderTests"', test_debug, test_release)


def parse_openstep_dict(text: str) -> dict:
    i = 0
    n = len(text)

    def skip():
        nonlocal i
        while i < n:
            c = text[i]
            if c in " \t\r\n":
                i += 1
            elif text.startswith("//", i):
                while i < n and text[i] != "\n":
                    i += 1
            elif text.startswith("/*", i):
                j = text.find("*/", i + 2)
                i = n if j < 0 else j + 2
            else:
                break

    def parse_str() -> str:
        nonlocal i
        skip()
        c = text[i]
        if c == '"':
            i += 1
            out = []
            while i < n and text[i] != '"':
                if text[i] == "\\":
                    i += 1
                    esc = text[i]
                    out.append({"n": "\n", "t": "\t", "r": "\r"}.get(esc, esc))
                    i += 1
                else:
                    out.append(text[i])
                    i += 1
            i += 1
            return "".join(out)
        out = []
        while i < n:
            c = text[i]
            if c in " \t\r\n{}();,":
                break
            if text.startswith("//", i) or text.startswith("/*", i):
                break
            out.append(c)
            i += 1
        return "".join(out)

    def parse_val():
        nonlocal i
        skip()
        c = text[i]
        if c == "{":
            i += 1
            d = {}
            while True:
                skip()
                if text[i] == "}":
                    i += 1
                    return d
                k = parse_str()
                skip()
                assert text[i] == "=", f"expected = at {i} for {k}"
                i += 1
                v = parse_val()
                skip()
                assert text[i] == ";", f"expected ; at {i} after {k}"
                i += 1
                d[k] = v
        elif c == "(":
            i += 1
            arr = []
            while True:
                skip()
                if text[i] == ")":
                    i += 1
                    return arr
                arr.append(parse_val())
                skip()
                if text[i] == ",":
                    i += 1
        else:
            return parse_str()

    root = parse_val()
    return root


INT_FIELDS = {
    "includeInIndex", "buildActionMask",
    "dstSubfolderSpec", "defaultConfigurationIsVisible", "proxyType",
    "runOnlyForDeploymentPostprocessing",
}
ID_LIST_FIELDS = {"children", "files", "buildPhases", "buildRules", "dependencies", "buildConfigurations", "targets"}
ID_REF_FIELDS = {
    "fileRef", "target", "productReference", "buildConfigurationList",
    "mainGroup", "productRefGroup", "targetProxy", "containerPortal", "TestTargetID", "remoteGlobalIDString",
}


def convert_and_validate(root: dict) -> dict:
    objs = root["objects"]
    for oid, obj in objs.items():
        assert "isa" in obj, f"Missing isa on {oid}: {obj}"
        for k, v in list(obj.items()):
            if k in INT_FIELDS and isinstance(v, str) and v.isdigit():
                obj[k] = int(v)
            elif k in ID_LIST_FIELDS and isinstance(v, list):
                for item in v:
                    assert isinstance(item, str) and item in objs, f"Dangling list ref {k}={item} in {oid} ({obj['isa']})"
            elif k in ID_REF_FIELDS and isinstance(v, str) and v != "0":
                assert v in objs, f"Dangling ref {k}={v} in {oid} ({obj['isa']})"
    assert root["rootObject"] in objs
    assert objs[root["rootObject"]]["isa"] == "PBXProject"
    return root



def main():
    PROJ_DIR.mkdir(parents=True, exist_ok=True)
    import plistlib
    root_dict = convert_and_validate(parse_openstep_dict(pbx.render()))
    with open(PROJ_DIR / "project.pbxproj", "wb") as fp:
        plistlib.dump(root_dict, fp, fmt=plistlib.FMT_XML)

    scheme_dir = PROJ_DIR / "xcshareddata" / "xcschemes"
    scheme_dir.mkdir(parents=True, exist_ok=True)
    scheme_xml = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1620"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES"
      buildArchitectures = "Automatic">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{app_target_id}"
               BuildableName = "XMediaDownloader.app"
               BlueprintName = "XMediaDownloader"
               ReferencedContainer = "container:XMediaDownloader.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES"
      shouldAutocreateTestPlan = "YES">
      <Testables>
         <TestableReference
            skipped = "NO"
            parallelizable = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{test_target_id}"
               BuildableName = "XMediaDownloaderTests.xctest"
               BlueprintName = "XMediaDownloaderTests"
               ReferencedContainer = "container:XMediaDownloader.xcodeproj">
            </BuildableReference>
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target_id}"
            BuildableName = "XMediaDownloader.app"
            BlueprintName = "XMediaDownloader"
            ReferencedContainer = "container:XMediaDownloader.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target_id}"
            BuildableName = "XMediaDownloader.app"
            BlueprintName = "XMediaDownloader"
            ReferencedContainer = "container:XMediaDownloader.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""
    (scheme_dir / "XMediaDownloader.xcscheme").write_text(scheme_xml, encoding="utf-8")
    print(f"Generated Xcode project at {PROJ_DIR} (app files: {len(app_swift_files)}, test files: {len(test_swift_files)})")


if __name__ == "__main__":
    main()
