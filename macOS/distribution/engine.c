/* A dedicated, isolated launcher for the bundled mail worker.
   No executable, module or script paths come from the caller. */
#define PY_SSIZE_T_CLEAN
#include <Python.h>
#include <mach-o/dyld.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void check(PyStatus s) {
    if (PyStatus_Exception(s)) Py_ExitStatusException(s);
}
static void module_path(PyConfig *cfg,const char *dir,const char *file) {
    char path[PATH_MAX];
    if(snprintf(path,sizeof(path),"%s/%s",dir,file) >= (int)sizeof(path)) exit(2);
    wchar_t *w=Py_DecodeLocale(path,NULL);
    if(!w) exit(2);
    check(PyWideStringList_Append(&cfg->module_search_paths,w));
    PyMem_RawFree(w);
}
int main(void) {
    char buf[PATH_MAX], executable[PATH_MAX],root[PATH_MAX],script[PATH_MAX];
    uint32_t size=sizeof(buf);
    if(_NSGetExecutablePath(buf,&size)!=0 || !realpath(buf,executable)) return 2;
    strlcpy(root,executable,sizeof(root));
    for(int i=0;i<2;i++) {
        char *end=strrchr(root,'/');
        if(!end) return 2;
        *end='\0';
    }
    if(snprintf(script,sizeof(script),"%s/Resources/engine.py",root)>=(int)sizeof(script)) return 2;
    setenv("SSL_CERT_FILE","/etc/ssl/cert.pem",1);
    PyPreConfig pre;
    PyPreConfig_InitIsolatedConfig(&pre);
    pre.utf8_mode=1;
    check(Py_PreInitialize(&pre));
    PyConfig config;
    PyConfig_InitIsolatedConfig(&config);
    config.site_import=0;
    config.write_bytecode=0;
    config.module_search_paths_set=1;
    config.parse_argv=0;
    check(PyConfig_SetBytesString(&config,&config.home,root));
    check(PyConfig_SetBytesString(&config,&config.program_name,executable));
    check(PyConfig_SetBytesString(&config,&config.executable,executable));
    check(PyConfig_SetBytesString(&config,&config.run_filename,script));
    char *args[]={script};
    check(PyConfig_SetBytesArgv(&config,1,args));
    module_path(&config,root,"Resources/stdlib.zip");
    module_path(&config,root,"Frameworks");
    check(Py_InitializeFromConfig(&config));
    PyConfig_Clear(&config);
    return Py_RunMain();
}
