
% Script to run in cronjob to do video backup copying files

task_name = 'copy_Video_Files';

% Assigned before the try so an early failure (e.g. the cd below) still
% leaves the trailing success check and the registry insert well defined.
successful_task = 0;

try
    cd('C:/Experiments/U19-pipeline-matlab/')
    startup_scheduled_tasks
    successful_task = 1;

    % startup_scheduled_tasks shares this workspace; re-assert task_name in
    % case a future change there clears it again.
    task_name = 'copy_Video_Files';
    rig = RigParameters.rig;

    log_scheduled_task_event(task_name, 'INFO', ...
        sprintf('rig=%s: starting video backup copy', rig));

    % Connect as the rig tech account. The copy needs the database to find its
    % sessions, so a failed connection ends the task.
    connect_scheduled_task_db

    % Both video types are copied first and their failures sent in one alert,
    % collated together so the alert stays within Slack's size limit.
    copy_failures = {};
    first_error = [];
    for video_type = {'pupillometry', 'posture_tracking'}
        % An error in one type is reported with the other type's failures
        % instead of replacing them.
        try
            [final_status, ~, failures] = copy_remote_video_files(rig, video_type{1});
        catch copy_err
            final_status = 0;
            failures = {sprintf('Unhandled error: %s', copy_err.message)};
            if isempty(first_error)
                first_error = copy_err;
            end
        end
        if ~final_status
            copy_failures = [copy_failures, strcat({[video_type{1} ': ']}, failures)]; %#ok<AGROW>
        else
            log_scheduled_task_event(task_name, 'INFO', sprintf( ...
                'rig=%s: copy_remote_video_files (%s) completed successfully', rig, video_type{1}));
        end
    end
    if ~isempty(copy_failures)
        successful_task = 0;
        % The first error a type threw keeps its stack trace in the alert.
        error_options = {};
        if ~isempty(first_error)
            type_error_info.message = first_error.message;
            type_error_info.stack = first_error.stack;
            error_options = {'error_info', type_error_info};
        end
        notify_scheduled_task_failure(task_name, rig, sprintf( ...
            'copy_remote_video_files failed:\n%s', collate_messages(copy_failures, 10)), ...
            error_options{:});
    end
catch err
    successful_task = 0;
    if ~exist('task_name', 'var')
        % Never let a missing task_name mask the error we are reporting.
        task_name = 'copy_Video_Files';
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
        sprintf('rig=%s: video backup copy task completed successfully', rig));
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
