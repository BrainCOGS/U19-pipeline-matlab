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

# Fast-forward only, without --autostash: local edits that clash with upstream
# make the pull fail (instead of leaving conflict markers in the tree). A failed
# pull is reported, and populate still runs on the code that is checked out.
pull_repo() {
    cd "$1"
    if ! git pull --ff-only; then
        ( cron_failure_report 1 "git pull --ff-only in $1 (the nightly populate continues on the current checkout)" ) || true
    fi
}

pull_repo "/home/u19prod@pu.win.princeton.edu/Datajoint_projs/ViRMEn/"
pull_repo "/home/u19prod@pu.win.princeton.edu/Datajoint_projs/U19-pipeline-matlab/"
matlab -nodisplay -nosplash -nodesktop -batch "run 'scripts/startup_virtual_machine.m'; run 'scripts/populate_tables.m';"


# 0 4 * * * /home/pu.win.princeton.edu/shans/run-ingest >>/tmp/datajoint-ingest.log 2>&1
