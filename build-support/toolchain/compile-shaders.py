from pathlib import Path
import os,subprocess,concurrent.futures
root=Path(__file__).resolve().parents[1];build=root/"build-dmc5"
env=os.environ.copy();env.update(WINEPREFIX=str(root/"toolchain/wine"),WINEDEBUG="-all",WINEDLLOVERRIDES="d3dcompiler_47=n")
env.pop("DISPLAY",None);env.pop("WAYLAND_DISPLAY",None)
# FXC's level-9 shader containers can retain their input path even after
# Qstrip_debug. Give this dedicated Wine prefix a neutral source-drive alias.
neutral=root/"toolchain/neutral-fxc-root"
(neutral/"src").mkdir(parents=True,exist_ok=True)
home_alias=neutral/"src/build"
if not home_alias.exists():home_alias.symlink_to(Path.home(),target_is_directory=True)
assert home_alias.resolve()==Path.home().resolve()
drive=root/"toolchain/wine/dosdevices/p:"
drive.parent.mkdir(parents=True,exist_ok=True)
if not drive.exists():drive.symlink_to(neutral,target_is_directory=True)
assert drive.resolve()==neutral.resolve()
def win(p):
 try:return "P:\\src\\build\\"+str(p.relative_to(Path.home())).replace("/","\\")
 except ValueError:return "Z:"+str(p).replace("/","\\")
jobs=[]
for lib in ("directxtk","directxtk12"):
 src=build/"_deps"/(lib+"-src")/"Src/Shaders";out=build/"shaders"/lib;out.mkdir(parents=True,exist_ok=True)
 for line in (src/"CompileShaders.cmd").read_text().splitlines():
  if not line.startswith("call :Compile"):continue
  parts=line.split(); kind=parts[1];name=parts[2];compute="Compute" in kind
  stage="cs" if compute else parts[3];entry=parts[3] if compute else parts[4]
  source=src/(name+(".hlsl" if compute or "HLSL" in kind else ".fx"));output=out/(name+"_"+entry+".inc")
  if output.exists() and output.stat().st_mtime>max(p.stat().st_mtime for p in src.iterdir() if p.is_file()):continue
  if lib=="directxtk":
   profile=stage+("_4_0" if "SM4" in kind else "_4_0_level_9_1")
   cmd=["wine64",str(root/"toolchain/fxc/fxc.exe"),win(source),"/nologo","/WX","/Ges","/Zi","/Zpc","/Qstrip_reflect","/Qstrip_debug","/T"+profile,"/E"+entry,"/Fh"+win(output),"/Vn"+name+"_"+entry]
  else:
   cmd=[str(root/"toolchain/dxc/bin/dxc"),str(source),"-WX","-Ges","-Zpc","-Qstrip_reflect","-Qstrip_debug","-HV","2021","-T",stage+"_6_0","-E",entry,"-Fh",str(output),"-Vn",name+"_"+entry]
  jobs.append((cmd,src))
def run(job):
 cmd,cwd=job;p=subprocess.run(cmd,cwd=cwd,env=env,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
 if p.returncode:raise RuntimeError(str(cmd)+"\n"+p.stdout)
 return cmd[-1]
with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
 for name in pool.map(run,jobs):print(name,flush=True)
print(f"Compiled {len(jobs)} shaders")
