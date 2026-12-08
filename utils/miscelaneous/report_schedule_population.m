function report_schedule_population(report, varargin)
% REPORT_SCHEDULE_POPULATION Sends what populate_schedule_for_tomorrow did as
% at most one message per channel, instead of one message per event.
%
%   report_schedule_population(report, ...)
%
%   report fields:
%     notes            cell of lines for rig_scheduling, e.g. that today was
%                      empty and was filled from an earlier day
%     failure_summary  cell of lines, one per insert that had failures, e.g.
%                      'Tomorrow (2026-12-09): *3 out of 25* failed'
%     failures         cell of failed entries from attempt_insert_schedule
%                      (index, subject_fullname, date, error_message)
%
%   Sends one plain message to rig_scheduling with every note, and one rich
%   message to dev_notifications (mentioning the devs group) with every
%   failure, the first max_failures of them in detail. Nothing is sent for an
%   empty list. A Slack error is a warning, so it doesn't fail the nightly job.
%
%   Name-value options (for tests):
%     'notify_fn'       default @send_slack_notification
%     'rich_notify_fn'  default @send_slack_notification_rich
%     'mention_users'   default: the devs group from lab.SlackGroups
%     'max_failures'    failures shown in detail (5)

    p = inputParser;
    addParameter(p, 'notify_fn', @send_slack_notification);
    addParameter(p, 'rich_notify_fn', @send_slack_notification_rich);
    addParameter(p, 'mention_users', []);
    addParameter(p, 'max_failures', 5, @isnumeric);
    parse(p, varargin{:});
    opt = p.Results;

    notes = field_or_empty(report, 'notes');
    failure_summary = field_or_empty(report, 'failure_summary');
    failures = field_or_empty(report, 'failures');

    if ~isempty(notes)
        try
            opt.notify_fn('rig_scheduling', strjoin(notes, newline));
        catch ME
            warning('populate_schedule_for_tomorrow:SlackError', ...
                'Failed sending Slack notification: %s', ME.message);
        end
    end

    if isempty(failures)
        return
    end

    text = sprintf('*Schedule insertion failures*\n\n%s', strjoin(failure_summary, newline));
    sections = {};
    for i = 1:min(numel(failures), opt.max_failures)
        entry = failures{i};
        section = struct();
        section.title = sprintf('Entry %d - %s', entry.index, entry.subject_fullname);
        section.text = sprintf('*Date*: %s\n*Error*: %s', entry.date, entry.error_message);
        sections{end+1} = section; %#ok<AGROW>
    end
    if numel(failures) > opt.max_failures
        note_section = struct();
        note_section.title = '';
        note_section.text = sprintf('_... and %d more failures not shown_', ...
            numel(failures) - opt.max_failures);
        sections{end+1} = note_section;
    end

    mention_users = opt.mention_users;
    if isempty(mention_users) && ~iscell(mention_users)
        mention_users = {};
        try
            mention_users{1} = fetch1(lab.SlackGroups & 'group_name="devs"', 'group_id');
        catch
            % No devs group: send without a mention.
        end
    end

    % send_slack_notification_rich warns and returns false instead of
    % throwing, so its result says whether the failures were delivered.
    try
        delivered = isequal(opt.rich_notify_fn('dev_notifications', ...
            'title', 'Schedule Insertion Failures', ...
            'text', text, ...
            'sections', sections, ...
            'mention_users', mention_users, ...
            'emoji', ':x:'), true);
        reason = 'Slack did not accept it';
    catch ME
        delivered = false;
        reason = ME.message;
    end
    if ~delivered
        warning('populate_schedule_for_tomorrow:SlackError', ...
            'Failed sending Slack notification: %s', reason);
    end
end


function value = field_or_empty(s, name)
    value = {};
    if isfield(s, name) && ~isempty(s.(name))
        value = s.(name);
    end
end
