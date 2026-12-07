#import "PythonBridge.h"
#import <Python/Python.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdlib.h>

@implementation PythonExecutionOutput
- (instancetype)initWithStdout:(NSString *)outText stderrText:(NSString *)errText exitCode:(NSInteger)code {
    if ((self = [super init])) {
        _stdoutText = [outText copy];
        _stderrText = [errText copy];
        _exitCode = code;
    }
    return self;
}
@end

@interface PythonRunControl () {
    atomic_bool _cancelled;
}
- (BOOL)isCancelled;
@end

@implementation PythonRunControl
- (instancetype)init {
    if ((self = [super init])) atomic_init(&_cancelled, false);
    return self;
}
- (void)cancel { atomic_store(&_cancelled, true); }
- (BOOL)isCancelled { return atomic_load(&_cancelled); }
@end

static PyObject *harness;
static NSString *initializationError;
static BOOL attemptedInitialization;

static NSString *ReadText(PyObject *object) {
    Py_ssize_t size = 0;
    const char *bytes = PyUnicode_AsUTF8AndSize(object, &size);
    return bytes ? [[NSString alloc] initWithBytes:bytes length:(NSUInteger)size encoding:NSUTF8StringEncoding] ?: @"" : @"";
}

static int InterruptTrace(PyObject *capsule, PyFrameObject *frame, int event, PyObject *argument) {
    PythonRunControl *control = (__bridge PythonRunControl *)PyCapsule_GetPointer(capsule, "AgentDeck.run");
    if (control.isCancelled) {
        PyCodeObject *code = PyFrame_GetCode(frame);
        BOOL bookkeeping = (PyObject *)code == PyFunction_GetCode(harness);
        Py_XDECREF(code);
        if (bookkeeping) return 0;
        PyErr_SetNone(PyExc_KeyboardInterrupt);
        return -1;
    }
    return 0;
}

@implementation PythonBridge

+ (NSString *)pythonVersionString { return @PY_VERSION; }

// Called on the interpreter queue. The GIL is released between runs even when
// GCD services successive requests using different OS threads.
+ (NSString *)startupErrorForResources:(NSString *)resources site:(NSString *)site {
    if (attemptedInitialization) return initializationError;
    attemptedInitialization = YES;

    NSString *stdlib = [resources stringByAppendingPathComponent:@"python-stdlib"];
    NSString *ca = [resources stringByAppendingPathComponent:@"cacert.pem"];
    NSString *script = [resources stringByAppendingPathComponent:@"agentdeck_python.py"];
    NSString *pip = [resources stringByAppendingPathComponent:@"pip.whl"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:ca] ||
        ![[NSFileManager defaultManager] fileExistsAtPath:pip] ||
        ![[NSFileManager defaultManager] fileExistsAtPath:script]) {
        return initializationError = @"Python support resources are missing.";
    }
    if (setenv("SSL_CERT_FILE", ca.fileSystemRepresentation, 1) != 0 ||
        setenv("REQUESTS_CA_BUNDLE", ca.fileSystemRepresentation, 1) != 0) {
        return initializationError = @"Cannot configure the bundled CA file.";
    }

    PyPreConfig preconfig;
    PyPreConfig_InitIsolatedConfig(&preconfig);
    preconfig.utf8_mode = 1;
    PyStatus status = Py_PreInitialize(&preconfig);
    if (PyStatus_Exception(status)) {
        return initializationError = [NSString stringWithUTF8String:status.err_msg ?: "Python preinitialization failed."];
    }
    PyConfig config;
    PyConfig_InitIsolatedConfig(&config);
    config.site_import = 0;
    config.write_bytecode = 0;
    config.buffered_stdio = 0;
    config.module_search_paths_set = 1;
    status = PyConfig_SetBytesString(&config, &config.home, resources.fileSystemRepresentation);
    for (NSString *path in @[stdlib, [stdlib stringByAppendingPathComponent:@"lib-dynload"], pip, site]) {
        if (PyStatus_Exception(status)) break;
        wchar_t *wide = Py_DecodeLocale(path.fileSystemRepresentation, NULL);
        if (!wide) {
            status = PyStatus_NoMemory();
            break;
        }
        status = PyWideStringList_Append(&config.module_search_paths, wide);
        PyMem_RawFree(wide);
    }
    if (!PyStatus_Exception(status)) status = Py_InitializeFromConfig(&config);
    if (PyStatus_Exception(status)) initializationError = [NSString stringWithUTF8String:status.err_msg ?: "Python initialization failed."];
    PyConfig_Clear(&config);
    if (initializationError) return initializationError;

    FILE *source = fopen(script.fileSystemRepresentation, "r");
    PyObject *scope = PyDict_New();
    PyObject *result = source && scope ? PyRun_FileEx(source, script.fileSystemRepresentation, Py_file_input, scope, scope, 1) : NULL;
    if (source && !scope) fclose(source);
    if (result) harness = Py_XNewRef(PyDict_GetItemString(scope, "execute"));
    if (!harness) {
        PyErr_Clear();
        initializationError = @"Cannot initialize the Python execution harness.";
    }
    Py_XDECREF(result);
    Py_XDECREF(scope);
    PyEval_SaveThread();
    return initializationError;
}

+ (PythonExecutionOutput *)executeMode:(NSString *)mode payload:(NSString *)payload cwd:(NSString *)cwd
                                  argv:(NSArray<NSString *> *)argv env:(NSDictionary<NSString *, NSString *> *)env
                                 input:(NSString *)input control:(PythonRunControl *)control {
    if (control.isCancelled) return [[PythonExecutionOutput alloc] initWithStdout:@"" stderrText:@"Interrupted" exitCode:130];
    PyGILState_STATE gil = PyGILState_Ensure();
    NSError *error = nil;
    NSData *json = [NSJSONSerialization dataWithJSONObject:@{
        @"mode": mode, @"payload": payload, @"cwd": cwd, @"argv": argv, @"env": env, @"input": input
    } options:0 error:&error];
    PyObject *arg = json ? PyUnicode_DecodeUTF8(json.bytes, (Py_ssize_t)json.length, "strict") : NULL;
    PyObject *capsule = PyCapsule_New((__bridge void *)control, "AgentDeck.run", NULL);
    PyObject *result = NULL;
    if (arg && capsule && harness) {
        PyEval_SetTrace(InterruptTrace, capsule);
        result = PyObject_CallOneArg(harness, arg);
        PyEval_SetTrace(NULL, NULL);
    }
    NSString *outText = @"";
    NSString *errText = error.localizedDescription ?: @"Python execution failed.";
    NSInteger code = 1;
    if (control.isCancelled || PyErr_ExceptionMatches(PyExc_KeyboardInterrupt)) {
        code = 130;
        errText = @"Interrupted";
    } else if (result && PyTuple_Check(result) && PyTuple_Size(result) == 3) {
        outText = ReadText(PyTuple_GetItem(result, 0));
        errText = ReadText(PyTuple_GetItem(result, 1));
        code = PyLong_AsLong(PyTuple_GetItem(result, 2));
    }
    Py_XDECREF(capsule);
    Py_XDECREF(arg);
    Py_XDECREF(result);
    PyErr_Clear();
    PyGILState_Release(gil);
    return [[PythonExecutionOutput alloc] initWithStdout:outText stderrText:errText exitCode:code];
}
@end
