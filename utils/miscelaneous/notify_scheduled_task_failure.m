function notify_scheduled_task_failure(task_name, rig, message, varargin)
% NOTIFY_SCHEDULED_TASK_FAILURE Log an ERROR event and send a Slack alert for
% a failed nightly scheduled task (e.g. a copy job run from Task Scheduler).
%
% Args:
%   task_name: short identifier for the scheduled task, e.g. 'copy_Video_Files'
%   rig: name of the rig/location the task ran on (RigParameters.rig)
%   message: description of the failure
%   varargin: optional name-value pairs
%       'webhook_name' - lab.SlackWebhooks entry to post to
%                        (default: 'dev_notifications')
%       'error_info'   - struct with .message/.stack (from a caught MException)
%       'slack_fn'     - function that sends the alert, called like
%                        send_slack_notification_rich (default). For tests.
%
% This both writes the failure to the scheduled-task log / Windows Event
% Viewer (via log_scheduled_task_event) and posts a Slack notification (via
% send_slack_notification_rich), so a failure is never silent even if one of
% the two channels is unavailable. The Slack alert is skipped, with a logged
% warning, when the task has not connected (scheduled_task_db_connected):
% its webhook lookup needs the database.
%
% Example:
%   notify_scheduled_task_failure('copy_Video_Files', RigParameters.rig, msg)

    p = inputParser;
    addParameter(p, 'webhook_name', 'dev_notifications', @ischar);
    addParameter(p, 'error_info', struct(), @isstruct);
    addParameter(p, 'slack_fn', @send_slack_notification_rich, ...
        @(x) isa(x, 'function_handle'));
    parse(p, varargin{:});

    log_scheduled_task_event(task_name, 'ERROR', ...
        sprintf('rig=%s: %s', rig, message));

    if ~scheduled_task_db_connected()
        log_scheduled_task_event(task_name, 'WARNING', sprintf( ...
            ['rig=%s: Slack alert not sent: no database connection to read ' ...
             'the webhook from lab.SlackWebhooks'], rig));
        return;
    end

    % send_slack_notification_rich warns instead of throwing, so its result
    % says whether the alert was delivered.
    try
        delivered = isequal(p.Results.slack_fn(p.Results.webhook_name, ...
            'title', sprintf('Scheduled Task Failed: %s', task_name), ...
            'text', message, ...
            'fields', {struct('title', 'Rig', 'value', rig), ...
                       struct('title', 'Task', 'value', task_name)}, ...
            'error_info', p.Results.error_info, ...
            'emoji', ':rotating_light:'), true);
        reason = 'Slack did not accept it';
    catch e
        delivered = false;
        reason = e.message;
        % Slack notification is best-effort; the failure is already recorded
        % in the log / Event Viewer even if this fails.
        warning('notify_scheduled_task_failure:SlackFailed', ...
            'Failed to send Slack failure notification: %s', e.message);
    end
    if ~delivered
        % The log says the alert never reached Slack, so nobody assumes it did.
        log_scheduled_task_event(task_name, 'WARNING', sprintf( ...
            'rig=%s: Slack alert not delivered: %s', rig, reason));
    end
end
