from pathlib import Path
import plistlib
work=Path.cwd()
f=plistlib.loads(Path("app.xml").read_bytes())
o=f['objects']
a='05A68AE64498B9A3C8A0A9E6'
p=f['rootObject']
ident=lambda n: '1243400044A22E8300FA'+('%04X'%n)
o[o[p]['mainGroup']]['children'].append(ident(1))
o[o[p]['productRefGroup']]['children'].append(ident(2))
o[p]['targets'].append(ident(3))
o[p]['attributes']['TargetAttributes'][ident(3)]={'TestTargetID':a,'CreatedOnToolsVersion':'26.5'}
o[ident(1)]={'isa':'PBXFileReference','lastKnownFileType':'sourcecode.swift','path':'UIProbe.swift','sourceTree':'<group>'}
o[ident(2)]={'isa':'PBXFileReference','explicitFileType':'wrapper.cfbundle','path':'UIProbe.xctest','sourceTree':'BUILT_PRODUCTS_DIR'}
o[ident(3)]={'isa':'PBXNativeTarget','productName':'UIProbe','name':'UIProbe','productReference':ident(2),'productType':'com.apple.product-type.bundle.ui-testing','buildConfigurationList':ident(5),'buildPhases':[ident(4)],'buildRules':[],'dependencies':[ident(7)]}
o[ident(4)]={'isa':'PBXSourcesBuildPhase','buildActionMask':'2147483647','files':[ident(6)],'runOnlyForDeploymentPostprocessing':'0'}
o[ident(5)]={'isa':'XCConfigurationList','buildConfigurations':[ident(9),ident(10)],'defaultConfigurationIsVisible':'0','defaultConfigurationName':'Release'}
o[ident(6)]={'isa':'PBXBuildFile','fileRef':ident(1)}
o[ident(7)]={'isa':'PBXTargetDependency','target':a,'targetProxy':ident(8)}
o[ident(8)]={'isa':'PBXContainerItemProxy','containerPortal':p,'proxyType':'1','remoteGlobalIDString':a,'remoteInfo':'BuddhaMail'}
for index,name in [(9,'Debug'),(10,'Release')]:
    o[ident(index)]={'isa':'XCBuildConfiguration','name':name,'buildSettings':{'PRODUCT_NAME':'$(TARGET_NAME)','PRODUCT_BUNDLE_IDENTIFIER':'com.local.buddhamail.tempuiprobe','GENERATE_INFOPLIST_FILE':'YES','SWIFT_VERSION':'5.0','IPHONEOS_DEPLOYMENT_TARGET':'17.0','SDKROOT':'iphoneos','TARGETED_DEVICE_FAMILY':'1','TEST_TARGET_NAME':'BuddhaMail','SUPPORTED_PLATFORMS':'iphonesimulator','CODE_SIGN_STYLE':'Automatic'}}
Path('BuddhaMail.xcodeproj/project.pbxproj').write_bytes(plistlib.dumps(f,fmt=plistlib.FMT_XML))
scheme=Path('BuddhaMail.xcodeproj/xcshareddata/xcschemes/BuddhaMail.xcscheme')
s=(work/scheme).read_text()
ref=f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{ident(3)}" BuildableName="UIProbe.xctest" BlueprintName="UIProbe" ReferencedContainer="container:BuddhaMail.xcodeproj"/>'
s=s.replace('</BuildActionEntries>','<BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="NO">'+ref+'</BuildActionEntry></BuildActionEntries>').replace('<Testables>','<Testables><TestableReference skipped="NO" parallelizable="NO">'+ref+'</TestableReference>')
scheme.write_text(s)

# Only the temporary simulator target has a synthetic cloud. Never access a live mailbox.
source=work/'BuddhaMail'/'App.swift'
body=source.read_text()
hook='private var store=InboxStore()'
assert body.count(hook)==1
source.write_text(body.replace(hook,'''private var store=InboxStore(serverSearch: { term, scope in
        guard scope == .archive && term.lowercased() == "orchard" else { return ([], false) }
        let older = Message(folder: .archive, uid: 801, validity: 70, subject: "Remote reservation", sender: "Jo Samples",
                            address: "jo@example.test", to: "sample@example.test", date: Date(timeIntervalSince1970: 1712000000),
                            body: "Meet by the orchard on Friday.", sourceServerPath: "Archive", read: true)
        return ([older], false)
    })'''))
