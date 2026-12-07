import importlib
import io
import json
import os
import runpy
import sys
import traceback


class Output(io.StringIO):
    limit = 512 * 1024

    def write(self, text):
        available = self.limit - self.tell()
        if available > 0:
            super().write(text[:available])
        return len(text)

    def getvalue(self):
        return super().getvalue() + ('\n[output limit reached]' if self.tell() >= self.limit else '')


def execute(raw):
    request = json.loads(raw)
    mode, payload = request['mode'], request['payload']
    original_streams = sys.stdin, sys.stdout, sys.stderr
    original_argv, original_path = sys.argv, sys.path[:]
    original_environment = os.environ.copy()
    original_cwd = os.getcwd()
    output, errors = Output(), Output()
    status = 0
    try:
        sys.stdin, sys.stdout, sys.stderr = io.StringIO(request['input']), output, errors
        sys.argv = request['argv']
        os.environ.update(request['env'])
        os.chdir(request['cwd'])
        # Keep bundled modules ahead of writable locations.
        sys.path.append(os.path.dirname(payload) if mode == 'file' else request['cwd'])
        if mode == 'file':
            runpy.run_path(payload, run_name='__main__')
        elif mode == 'module':
            runpy.run_module(payload, run_name='__main__', alter_sys=True)
        elif mode == 'code':
            exec(compile(payload, '<agentdeck>', 'exec'), {'__name__': '__main__', '__file__': '<agentdeck>'})
        else:
            raise ValueError('Unknown Python execution mode')
    except SystemExit as error:
        if isinstance(error.code, int):
            status = error.code
        elif error.code is not None:
            print(error.code, file=errors)
            status = 1
    except KeyboardInterrupt:
        print('Interrupted', file=errors)
        status = 130
    except BaseException:
        traceback.print_exc(file=errors)
        status = 1
    finally:
        sys.stdin, sys.stdout, sys.stderr = original_streams
        sys.argv, sys.path = original_argv, original_path
        os.environ.clear()
        os.environ.update(original_environment)
        os.chdir(original_cwd)
        importlib.invalidate_caches()
    return output.getvalue(), errors.getvalue(), status
