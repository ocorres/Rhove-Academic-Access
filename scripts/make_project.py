#!/usr/bin/env python3
"""Rebuild the dependency-free Xcode project with Python's standard library.
The generated project is checked in; users do not need to run this script.
"""
import hashlib
import plistlib
from pathlib import Path

root = Path(__file__).resolve().parents[1]
objects = {}
def key(name):
    return hashlib.sha1(name.encode()).hexdigest()[:24].upper()
def obj(identifier, isa, **kwargs):
    ident = key(identifier)
    objects[ident] = dict(isa=isa, **kwargs)
    return ident

source_files = sorted(root.glob('Rhove/**/*.swift'))
media_files = sorted(root.glob('Rhove/Media/*'))
app_refs, source_builds, resource_builds = [], [], []
for file in source_files + media_files + [root / 'Rhove/Assets.xcassets']:
    path = file.relative_to(root).as_posix()
    typ = 'folder.assetcatalog' if file.suffix == '.xcassets' else ('sourcecode.swift' if file.suffix == '.swift' else ('image.jpeg' if file.suffix == '.jpg' else 'file'))
    ref = obj(path, 'PBXFileReference', lastKnownFileType=typ, path=path, sourceTree='<group>')
    app_refs.append(ref)
    build = obj(path + ':build', 'PBXBuildFile', fileRef=ref)
    (source_builds if file.suffix == '.swift' else resource_builds).append(build)

test_path = 'RhoveUITests/RhoveUITests.swift'
test_ref = obj(test_path, 'PBXFileReference', lastKnownFileType='sourcecode.swift', path=test_path, sourceTree='<group>')
test_build = obj(test_path + ':build', 'PBXBuildFile', fileRef=test_ref)
app_product = obj('Rhove.app', 'PBXFileReference', explicitFileType='wrapper.application', path='Rhove.app', sourceTree='BUILT_PRODUCTS_DIR')
test_product = obj('RhoveUITests.xctest', 'PBXFileReference', explicitFileType='wrapper.cfbundle', path='RhoveUITests.xctest', sourceTree='BUILT_PRODUCTS_DIR')
products = obj('products', 'PBXGroup', children=[app_product, test_product], name='Products', sourceTree='<group>')
app_group = obj('app-group', 'PBXGroup', children=app_refs, name='Rhove', sourceTree='<group>')
test_group = obj('test-group', 'PBXGroup', children=[test_ref], name='UI Tests', sourceTree='<group>')
main_group = obj('main-group', 'PBXGroup', children=[app_group, test_group, products], sourceTree='<group>')

def configurations(name, settings):
    configs = []
    for mode in ['Debug', 'Release']:
        opts = dict(settings)
        opts['SWIFT_OPTIMIZATION_LEVEL'] = '-Onone' if mode == 'Debug' else '-O'
        if mode == 'Debug': opts['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] = 'DEBUG'
        configs.append(obj(name + mode, 'XCBuildConfiguration', name=mode, buildSettings=opts))
    return obj(name+'configs', 'XCConfigurationList', buildConfigurations=configs, defaultConfigurationIsVisible=0, defaultConfigurationName='Release')

project_configs = configurations('project', dict(
    SDKROOT='iphoneos', IPHONEOS_DEPLOYMENT_TARGET='17.0', SWIFT_VERSION='5.0',
    CLANG_ENABLE_MODULES='YES', CLANG_ENABLE_OBJC_ARC='YES', ENABLE_TESTABILITY='YES',
    DEBUG_INFORMATION_FORMAT='dwarf', GCC_C_LANGUAGE_STANDARD='gnu17'))
app_configs = configurations('app', dict(
    PRODUCT_NAME='$(TARGET_NAME)', PRODUCT_BUNDLE_IDENTIFIER='works.corres.rhove.demo',
    CODE_SIGN_STYLE='Automatic', GENERATE_INFOPLIST_FILE='YES', INFOPLIST_FILE='Rhove/Info.plist',
    ASSETCATALOG_COMPILER_APPICON_NAME='AppIcon', INFOPLIST_KEY_CFBundleDisplayName='Rhove', INFOPLIST_KEY_UILaunchScreen_Generation='YES',
    INFOPLIST_KEY_UIApplicationSceneManifest_Generation='YES',
    INFOPLIST_KEY_UISupportedInterfaceOrientations='UIInterfaceOrientationPortrait',
    TARGETED_DEVICE_FAMILY='1', SUPPORTED_PLATFORMS='iphoneos iphonesimulator',
    SUPPORTS_MACCATALYST='NO', MARKETING_VERSION='0.1.0', CURRENT_PROJECT_VERSION='1',
    LD_RUNPATH_SEARCH_PATHS=['$(inherited)', '@executable_path/Frameworks']))
test_configs = configurations('test', dict(
    PRODUCT_NAME='$(TARGET_NAME)', PRODUCT_BUNDLE_IDENTIFIER='works.corres.rhove.demo.uitests',
    GENERATE_INFOPLIST_FILE='YES', CODE_SIGN_STYLE='Automatic', TEST_TARGET_NAME='Rhove',
    TARGETED_DEVICE_FAMILY='1', SUPPORTED_PLATFORMS='iphoneos iphonesimulator'))

def phase(name, isa, files):
    return obj(name, isa, buildActionMask=2147483647, files=files, runOnlyForDeploymentPostprocessing=0)
app_phases = [phase('app-sources','PBXSourcesBuildPhase',source_builds),
              phase('app-frameworks','PBXFrameworksBuildPhase',[]),
              phase('app-resources','PBXResourcesBuildPhase',resource_builds)]
app_target = obj('app-target','PBXNativeTarget', buildConfigurationList=app_configs,
    buildPhases=app_phases, buildRules=[], dependencies=[], name='Rhove', productName='Rhove',
    productReference=app_product, productType='com.apple.product-type.application')
proxy = obj('proxy','PBXContainerItemProxy', containerPortal=key('project'), proxyType=1,
    remoteGlobalIDString=app_target, remoteInfo='Rhove')
dependency = obj('dependency','PBXTargetDependency', target=app_target, targetProxy=proxy)
test_target = obj('test-target','PBXNativeTarget', buildConfigurationList=test_configs,
    buildPhases=[phase('test-sources','PBXSourcesBuildPhase',[test_build]), phase('test-frameworks','PBXFrameworksBuildPhase',[])],
    buildRules=[], dependencies=[dependency], name='RhoveUITests', productName='RhoveUITests',
    productReference=test_product, productType='com.apple.product-type.bundle.ui-testing')
project = obj('project','PBXProject', attributes={'LastUpgradeCheck':'1600', 'BuildIndependentTargetsInParallel':'YES'},
    buildConfigurationList=project_configs, compatibilityVersion='Xcode 14.0', developmentRegion='en',
    hasScannedForEncodings=0, knownRegions=['en','Base'], mainGroup=main_group,
    productRefGroup=products, projectDirPath='', projectRoot='', targets=[app_target,test_target])

folder = root/'Rhove.xcodeproj'
folder.mkdir(exist_ok=True)
(folder/'project.pbxproj').write_bytes(plistlib.dumps(dict(archiveVersion='1', classes={}, objectVersion='56', objects=objects, rootObject=project), sort_keys=False))
schemes = folder/'xcshareddata/xcschemes'
schemes.mkdir(parents=True, exist_ok=True)
def reference(ident, name, product):
    return f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{ident}" BuildableName="{product}" BlueprintName="{name}" ReferencedContainer="container:Rhove.xcodeproj"/>'
app = reference(app_target,'Rhove','Rhove.app')
test = reference(test_target,'RhoveUITests','RhoveUITests.xctest')
(schemes/'Rhove.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.3">
 <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries>
  <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{app}</BuildActionEntry>
  <BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="NO">{test}</BuildActionEntry>
 </BuildActionEntries></BuildAction>
 <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"><Testables><TestableReference skipped="NO">{test}</TestableReference></Testables></TestAction>
 <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{app}</BuildableProductRunnable></LaunchAction>
 <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{app}</BuildableProductRunnable></ProfileAction>
 <AnalyzeAction buildConfiguration="Debug"/>
 <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''')
print(f'Generated {folder.name}: {len(source_files)} Swift sources, {len(media_files)} media assets, 1 UI test target.')
