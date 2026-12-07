
% Script to run in cronjob to copy files that are not tracked in the DB

task_name = 'copy_noDB_Files';

% Assigned before the try so an early failure (e.g. the cd below) still
% leaves the trailing success check and the registry insert well defined.
successful_task = 0;

try
    cd('C:/Experiments/U19-pipeline-matlab/')
    startup_scheduled_tasks
    successful_task = 1;

    % startup_scheduled_tasks shares this workspace; re-assert task_name in
    % case a future change there clears it again.
    task_name = 'copy_noDB_Files';
    rig = RigParameters.rig;

    log_scheduled_task_event(task_name, 'INFO', ...
        sprintf('rig=%s: starting noDB backup copy', rig));

    % Connect as the rig tech account for the registry row at the end. The
    % copy needs no database, so a failed connection is reported and the
    % files are copied anyway.
    try
        connect_scheduled_task_db
    catch connect_err
        successful_task = 0;
        notify_scheduled_task_failure(task_name, rig, ...
            sprintf('Database connection failed; copying noDB files anyway: %s', ...
                connect_err.message));
    end

    [status, msg] = copy_noDB_backup_files();
    if ~status
        successful_task = 0;
        notify_scheduled_task_failure(task_name, rig, ...
            sprintf('copy_noDB_backup_files failed: %s', msg));
    else
        log_scheduled_task_event(task_name, 'INFO', ...
            sprintf('rig=%s: copy_noDB_backup_files completed successfully', rig));
    end
catch err
    successful_task = 0;
    if ~exist('task_name', 'var')
        % Never let a missing task_name mask the error we are reporting.
        task_name = 'copy_noDB_Files';
    end
    try
        rig = RigParameters.rig;
    catch
        rig = 'unknown';
    end
    error_info.message = err.message;
    error_info.stack = err.stack;
    notify_scheduled_task_failure(task_name, rig, ...
        sprintf('Unhandled error: %s', err.message), 'error_info', error_info);
end

if successful_task
    log_scheduled_task_event(task_name, 'INFO', ...
        sprintf('rig=%s: noDB backup copy task completed successfully', rig));
end

% Never throws, so the error that stopped the task stays the last one logged.
if ~record_scheduled_task_run(task_name, successful_task)
    successful_task = 0;
end

% Propagate failure as a nonzero exit code so Task Scheduler's "Last Run
% Result" / History reflect whether the task actually succeeded.
if ~successful_task
    exit(1);
end
