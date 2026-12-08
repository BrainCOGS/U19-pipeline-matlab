#!/bin/bash
CRON_JOB_NAME="call_u19_night_cronjob.sh"
CRON_FAILURE_HELPER_DIR="/home/u19prod@pu.win.princeton.edu/Datajoint_projs/U19-pipeline_python/u19_pipeline/automatic_job"
source "$CRON_FAILURE_HELPER_DIR/cron_failure_handler.sh"
echo $(pwd)

# Startup files aren't errexit-safe; a nonzero status there isn't a job failure.
cron_failure_pause
source /home/u19prod@pu.win.princeton.edu/.bashrc
source /home/u19prod@pu.win.princeton.edu/.bash_profile
cron_failure_resume

cd "/home/u19prod@pu.win.princeton.edu/Datajoint_projs/ViRMEn/"
git pull --autostash

cd "/home/u19prod@pu.win.princeton.edu/Datajoint_projs/U19-pipeline-matlab/"
git pull --autostash
matlab -nodisplay -nosplash -nodesktop -batch "run 'scripts/startup_virtual_machine.m'; run 'scripts/populate_tables.m';"


# 0 4 * * * /home/pu.win.princeton.edu/shans/run-ingest >>/tmp/datajoint-ingest.log 2>&1
