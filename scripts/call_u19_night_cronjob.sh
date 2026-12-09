#!/bin/bash
CRON_JOB_NAME="call_u19_night_cronjob.sh"
CRON_FAILURE_HELPER_DIR="/home/u19prod@pu.win.princeton.edu/Datajoint_projs/U19-pipeline_python/u19_pipeline/automatic_job"
source "$CRON_FAILURE_HELPER_DIR/cron_failure_handler.sh"
echo $(pwd)

# Handlers older than U19-pipeline-python#235 have no cron_failure_pause/resume.
# Define them here so this wrapper doesn't fail with "command not found" while
# the prod Python checkout is behind.
if ! declare -F cron_failure_pause >/dev/null; then
    cron_failure_pause() { trap - ERR; set +e +E; }
    cron_failure_resume() { set -E -e; trap 'cron_failure_report "$?" "$BASH_COMMAND"' ERR; }
fi

# Startup files aren't errexit-safe; a nonzero status there isn't a job failure.
cron_failure_pause
source /home/u19prod@pu.win.princeton.edu/.bashrc
source /home/u19prod@pu.win.princeton.edu/.bash_profile
cron_failure_resume

# --autostash keeps harmless local edits on the prod checkouts across pulls.
# When a stashed edit clashes with upstream, git leaves conflict markers in the
# file and still exits 0; those files are put back to the pulled version (the
# edits stay in `git stash list`) so MATLAB never runs on conflict markers.
# Any problem is reported, and populate still runs on the code checked out.
# Handlers from U19-pipeline-python#240 on send these as warnings; older ones
# only have cron_failure_report, which words it as a failure.
report_pull_problem() {
    if declare -F cron_failure_warn >/dev/null; then
        cron_failure_warn "$1; the nightly populate continues"
    else
        ( cron_failure_report 1 "$1 (the nightly populate continues)" ) || true
    fi
}

pull_repo() {
    local dir=$1 conflicted
    if ! cd "$dir" || ! git pull --autostash; then
        report_pull_problem "git pull --autostash in $dir"
        return 0
    fi
    conflicted=$(git diff --name-only --diff-filter=U)
    if [ -n "$conflicted" ]; then
        git diff -z --name-only --diff-filter=U | xargs -0 git checkout HEAD --
        git reset -q
        report_pull_problem "git pull --autostash in $dir: local edits conflicted in $(echo $conflicted), reset to upstream, edits kept in git stash"
    fi
}

pull_repo "/home/u19prod@pu.win.princeton.edu/Datajoint_projs/ViRMEn/"
pull_repo "/home/u19prod@pu.win.princeton.edu/Datajoint_projs/U19-pipeline-matlab/"

cd "/home/u19prod@pu.win.princeton.edu/Datajoint_projs/U19-pipeline-matlab/"
matlab -nodisplay -nosplash -nodesktop -batch "run 'scripts/startup_virtual_machine.m'; run 'scripts/populate_tables.m';"


# 0 4 * * * /home/pu.win.princeton.edu/shans/run-ingest >>/tmp/datajoint-ingest.log 2>&1
