function recorded = record_scheduled_task_run(task_name, successful, insert_fn)
% RECORD_SCHEDULED_TASK_RUN Add a nightly task's run to
% action.RigsScheduledTaskRegistry without ever throwing.
%
%   recorded = record_scheduled_task_run(task_name, successful) inserts the
%   row when the task connected (scheduled_task_db_connected) and returns
%   true. Otherwise, or when the insert fails, it logs why and returns false,
%   so the error that stopped the task stays the last one logged.
%
%   record_scheduled_task_run(..., insert_fn) calls insert_fn(task_name,
%   successful) instead of
%   action.RigsScheduledTaskRegistry.insert_rig_scheduled_task_registry.
%   For tests.

if nargin < 3
    insert_fn = @action.RigsScheduledTaskRegistry.insert_rig_scheduled_task_registry;
end

recorded = false;

if ~scheduled_task_db_connected()
    log_scheduled_task_event(task_name, 'ERROR', ...
        ['Run not recorded in action.RigsScheduledTaskRegistry: ' ...
         'no database connection']);
    return;
end

try
    insert_fn(task_name, successful);
    recorded = true;
catch err
    log_scheduled_task_event(task_name, 'ERROR', sprintf( ...
        'Run not recorded in action.RigsScheduledTaskRegistry: %s', err.message));
end
end
