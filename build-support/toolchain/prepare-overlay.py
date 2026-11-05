from pathlib import Path
import json,difflib,hashlib,subprocess
root=Path(__file__).resolve().parents[1]; src=root/"REFramework"; dest=root/"toolchain/compat-overlay"; dest.mkdir(exist_ok=True)
changes={
"src/mods/Hooks.cpp": [("::##","::"),("##>",">"),("##(","("),("##*","*"),(".##","."),("##.","."),("##)",")"),("void Hooks::RenderLayerHook<","template<> void Hooks::RenderLayerHook<")],
"src/Mod.hpp": [("::##","::")],
"include/reframework/API.hpp": [("static inline std::unique_ptr<API> s_instance{};","static std::unique_ptr<API> s_instance;")],
"shared/sdk/RETypeDB.hpp": [("decltype(reinterpret_cast<const sdk::tdb84::TDB*>(nullptr)->field)","std::decay_t<decltype(static_cast<const sdk::tdb84::TDB*>(nullptr)->field)>")],
"src/D3D12Hook.hpp": [("static inline Streamline s_streamline{};", "static Streamline s_streamline;" )],
"shared/sdk/RENativeArray.hpp": [("clear();\n            return;", "clear();\n            return true;")],
"shared/sdk/REManagedObject.hpp": [("method_func(&params->params, sdk::get_thread_context());", "method_func(&params->params, reinterpret_cast<::REThreadContext*>(sdk::get_thread_context()));")],
"dependencies/nlohmann/json.hpp": [("auto* const end = std::remove(number_buffer.begin()", "auto const end = std::remove(number_buffer.begin()"),("auto* const dec_pos = std::find(number_buffer.begin()", "auto const dec_pos = std::find(number_buffer.begin()")],
}
roots=[]; patch=[]
for name,repls in changes.items():
 p=src/name; before=p.read_text(); after=before
 for old,new in repls:
  assert old in after,(name,old)
  after=after.replace(old,new)
 if name=="src/D3D12Hook.hpp":after+="\ninline D3D12Hook::Streamline D3D12Hook::s_streamline{};\n"
 if name=="include/reframework/API.hpp":after+="\ninline std::unique_ptr<reframework::API> reframework::API::s_instance{};\n"
 out=dest/name;out.parent.mkdir(parents=True,exist_ok=True)
 if not out.exists() or out.read_text()!=after:out.write_text(after)
 roots.append({"type":"file","name":str(p),"external-contents":str(out)})
 patch.extend(difflib.unified_diff(before.splitlines(True),after.splitlines(True),fromfile="a/"+name,tofile="b/"+name))
# Real case-alias symlink so Ninja can stat its header dependency.
alias=root/"xwin/sdk/include/um/DirectxColors.h"
if not alias.exists():alias.symlink_to("directxcolors.h")
(root/"clang-compat.patch").write_text("".join(patch))
(root/"toolchain/overlay.json").write_text(json.dumps({"version":0,"case-sensitive":False,"use-external-names":False,"roots":roots}))

# A forced include makes Ninja track changes to virtual replacement bytes.
content="#pragma once\n// overlay sha256: "+hashlib.sha256("".join(patch).encode()).hexdigest()+"\n"
stamp=root/"toolchain/compat-stamp.h"
if not stamp.exists() or stamp.read_text()!=content:stamp.write_text(content)
(root/"build-system.patch").write_text(subprocess.check_output(["git","-C",str(src),"diff","--","CMakeLists.txt"],text=True))
