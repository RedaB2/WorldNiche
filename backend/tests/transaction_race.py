"""Order two psql sessions by observed lock contention in the disposable database."""

from contextlib import contextmanager
import subprocess
import time


def expect_sqlstate(expression, state):
    """Fail on either a successful call or an unexpected SQLSTATE."""
    return f"""do $$ begin
        perform {expression};
        raise exception 'Expected SQLSTATE {state}' using errcode='P0004';
    exception when sqlstate '{state}' then null; end $$;"""


def session(command):
    return subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)


@contextmanager
def holding(command, sql):
    with session(command) as left:
        left.stdin.write("set statement_timeout='10s'; set idle_in_transaction_session_timeout='10s'; begin;\n" + sql
                         + "\nselect 'held:' || pg_backend_pid();\n")
        left.stdin.flush()
        rows = []
        for line in left.stdout:
            if line.startswith("held:"):
                holder = int(line.split(":")[1])
                break
            rows.append(line.strip())
        else:
            raise AssertionError("First transaction never acquired its lock")
        yield holder, rows
        left.stdin.write("commit;\n")
        left.stdin.close()
        if left.wait(timeout=10):
            raise AssertionError("First transaction failed to commit")


def race(command, first, second, *, while_held=None):
    """Return the first session's rows and the waiting session's output after commit."""
    with session(command) as right:
        with holding(command, first) as (holder, rows):
            if while_held:
                while_held()
            right.stdin.write("set statement_timeout='10s'; select pg_backend_pid();\n" + second + "\n")
            right.stdin.close()
            waiter = int(right.stdout.readline())
            query = f"select {holder} = any(pg_blocking_pids({waiter}));"
            deadline = time.monotonic() + 5
            while subprocess.check_output([*command, "-c", query], text=True, timeout=10).strip() != "t":
                if right.poll() is not None or time.monotonic() > deadline:
                    raise AssertionError("Second transaction did not wait for the first")
                time.sleep(0.02)
        result = right.stdout.read().strip()
        if right.wait(timeout=10):
            raise AssertionError("Second transaction failed after lock release")
        return rows, result
