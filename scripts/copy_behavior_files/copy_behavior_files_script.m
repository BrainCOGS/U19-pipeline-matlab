
% Script to run in cronjob to do behavior backup copying files

task_name = 'copy_Behavior_Files';

% Assigned before the try so an early failure (e.g. the cd below) still
% leaves the trailing success check and the registry insert well defined.
successful_task = 0;

try
    cd('C:/Experiments/U19-pipeline-matlab/')
    startup_scheduled_tasks
    successful_task = 1;

    % startup_scheduled_tasks shares this workspace; re-assert task_name in
    % case a future change there clears it again.
    task_name = 'copy_Behavior_Files';
    rig = RigParameters.rig;

    log_scheduled_task_event(task_name, 'INFO', ...
        sprintf('rig=%s: starting behavior backup copy', rig));

    % Connect as the rig tech account. The copy needs the database to find its
    % sessions, so a failed connection ends the task.
    connect_scheduled_task_db

    [final_status, msg, missing_files, aborted_runs] = copy_remote_behavior_files(rig);
    if ~isempty(aborted_runs)
        log_scheduled_task_event(task_name, 'INFO', sprintf( ...
            'rig=%s: flagged invalid_session, aborted before a file was saved (no file on the rig or on cup): %s', ...
            rig, collate_messages(aborted_runs, 10, [], 'session(s)')));
    end
    if ~isempty(missing_files)
        % Not an error for the task: the file may be saved somewhere else.
        % populate_tables alerts after 3 days about every session still
        % without its records (find_sessions_missing_records).
        log_scheduled_task_event(task_name, 'WARNING', sprintf( ...
            'rig=%s: no behavior file on the rig or on cup for %s', rig, ...
            collate_messages(missing_files, 10, [], 'session(s)')));
    end
    if ~final_status
        successful_task = 0;
        notify_scheduled_task_failure(task_name, rig, ...
            sprintf('copy_remote_behavior_files failed: %s', msg));
    else
        log_scheduled_task_event(task_name, 'INFO', ...
            sprintf('rig=%s: copy_remote_behavior_files completed successfully', rig));
    end
catch err
    successful_task = 0;
    if ~exist('task_name', 'var')
        % Never let a missing task_name mask the error we are reporting.
        task_name = 'copy_Behavior_Files';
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
        sprintf('rig=%s: behavior backup copy task completed successfully', rig));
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
