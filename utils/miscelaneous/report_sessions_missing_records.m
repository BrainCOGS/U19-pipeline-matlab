function sent = report_sessions_missing_records(missing, varargin)
% REPORT_SESSIONS_MISSING_RECORDS Send one Slack alert listing the sessions
% that still lack pipeline records (find_sessions_missing_records).
%
%   sent = report_sessions_missing_records(missing, ...)
%   sent = report_sessions_missing_records(@find_sessions_missing_records, ...)
%
%   missing is find_sessions_missing_records' result, or a function that
%   returns it: then it is called at most once a day, since populate_tables
%   runs every hour and the list goes by session date, so it only grows from
%   one day to the next. A run whose message Slack didn't accept checks again
%   on the next run.
%
%   One message, one section per rig (most sessions first): how many sessions,
%   their dates, how many have no behavior file on cup (the rig's copy job)
%   versus a file on cup that wasn't ingested (populate), and a few examples.
%
%   populate_tables calls this every run. A message is sent when a session
%   appears that the last message didn't list, or on a later calendar day
%   ('repeat_days') if sessions are still missing. Calendar days, not hours,
%   so a nightly run that ends a little earlier than the night before still
%   sends. Sessions being ingested (fewer missing, or a session now missing a
%   later table) send nothing. One message says when the list is empty.
%
%   Name-value options:
%     'webhook_name'   lab.SlackWebhooks entry
%                      (default 'automation_pipeline_error_notification')
%     'state_file'     remembers the last message between runs
%                      (default <prefdir>/u19_sessions_missing_records.mat:
%                      MATLAB's settings folder, which survives reboots and
%                      temp cleanup. Each user and machine running
%                      populate_tables has its own, and a lost file means
%                      the alert is sent again on the next run.)
%     'repeat_days'    calendar days before the same sessions are sent again (1)
%     'min_age_days'   only for the message text (3)
%     'mention_users'  Slack ids to mention (default none)
%     'slack_fn'       sends the message, called like send_slack_notification_rich
%                      and returning true when Slack accepted it. For tests.
%     'now'            the current time, for tests
%
%   Returns true when a message was sent. Never throws: when Slack doesn't
%   accept the message it is a warning, nothing is remembered, and the message
%   is sent again on the next run.

    p = inputParser;
    addParameter(p, 'webhook_name', 'automation_pipeline_error_notification', @ischar);
    addParameter(p, 'state_file', ...
        fullfile(prefdir, 'u19_sessions_missing_records.mat'), @ischar);
    addParameter(p, 'repeat_days', 1, @isnumeric);
    addParameter(p, 'min_age_days', 3, @isnumeric);
    addParameter(p, 'mention_users', {}, @iscell);
    addParameter(p, 'slack_fn', @send_slack_notification_rich, ...
        @(f) isa(f, 'function_handle'));
    addParameter(p, 'now', datetime('now'), @(t) isa(t, 'datetime'));
    parse(p, varargin{:});
    opt = p.Results;

    sent = false;
    last = read_state(opt.state_file);
    % populate_tables runs every hour and the list only grows from one day to
    % the next, so once the check (one look at cup per session) ran today it
    % isn't run again until tomorrow.
    if isa(missing, 'function_handle')
        if ~isempty(last) && dateshift(opt.now, 'start', 'day') == ...
                dateshift(last.checked_at, 'start', 'day')
            fprintf('Sessions missing records were already checked today; not checked again.\n');
            return
        end
        missing = missing();
    end
    ids = arrayfun(@session_id, missing, 'UniformOutput', false);

    if isempty(missing)
        fprintf('No sessions missing records\n');
        if ~isempty(last) && ~isempty(last.ids)
            sent = send(opt, 'title', 'Sessions caught up', 'emoji', ':white_check_mark:', ...
                'text', sprintf(['No session is missing records any more (%d were in ' ...
                    'the last alert): they were ingested or flagged by hand.'], numel(last.ids)));
            if sent
                write_state(opt.state_file, {}, opt.now, opt.now);
            end
        else
            write_state(opt.state_file, {}, last_sent_at(last), opt.now);
        end
        return
    end

    text = sprintf(['%d session(s) are still missing pipeline records at least %d days ' ...
        'after they ran. They are not flagged automatically: fix the copy or ' ...
        'ingestion, or set invalid_session / is_bad_session by hand if a session ' ...
        'really is bad. Sent again every %g day(s) while still missing.'], ...
        numel(missing), opt.min_age_days, opt.repeat_days);
    sections = rig_sections(missing);
    fprintf('%s\n', text);
    for i = 1:numel(sections)
        fprintf('%s\n%s\n', sections{i}.title, sections{i}.text);
    end

    days_since = days(dateshift(opt.now, 'start', 'day') - ...
        dateshift(datetime(last_sent_at(last)), 'start', 'day'));
    if ~isempty(last) && all(ismember(ids, last.ids)) && days_since < opt.repeat_days
        fprintf('No session beyond the alert sent at %s; not sent again.\n', char(last.sent_at));
        write_state(opt.state_file, last.ids, last.sent_at, opt.now);
        return
    end

    sent = send(opt, 'title', 'Sessions missing records', 'emoji', ':warning:', ...
        'text', text, 'sections', sections, 'mention_users', opt.mention_users);
    if sent
        write_state(opt.state_file, ids, opt.now, opt.now);
    end
end


function ok = send(opt, varargin)
% True only when Slack accepted the message: send_slack_notification_rich
% warns instead of throwing, so its result is what says it was delivered.
    try
        ok = isequal(opt.slack_fn(opt.webhook_name, varargin{:}), true);
        reason = 'Slack did not accept it (see the warning above)';
    catch err
        ok = false;
        reason = err.message;
    end
    if ~ok
        warning('report_sessions_missing_records:SlackFailed', ...
            'Could not send the sessions missing records to Slack: %s', reason);
    end
end


function t = last_sent_at(last)
    if isempty(last)
        t = NaT;
    else
        t = last.sent_at;
    end
end


function sections = rig_sections(missing)
    MAX_RIGS = 20;
    MAX_EXAMPLES = 5;
    rigs = {missing.session_location};
    [names, ~, idx] = unique(rigs);
    counts = accumarray(idx(:), 1);
    [counts, order] = sort(counts, 'descend');

    sections = {};
    for r = 1:min(MAX_RIGS, numel(names))
        rows = missing(idx == order(r));
        dates = sort({rows.session_date});
        on_cup = [rows.file_on_cup];
        lines = {sprintf('behavior file not on cup: %d | on cup but not ingested: %d', ...
            sum(on_cup == 0), sum(on_cup == 1))};
        n_unknown = sum(isnan(on_cup));
        if n_unknown > 0
            lines{1} = sprintf('%s | path unknown: %d', lines{1}, n_unknown);
        end
        n_unfinished = sum([rows.is_finished] == 0);
        if n_unfinished > 0
            lines{1} = sprintf('%s | unfinished: %d', lines{1}, n_unfinished);
        end
        [~, newest_first] = sort({rows.session_date});
        rows = rows(fliplr(newest_first));
        for i = 1:min(MAX_EXAMPLES, numel(rows))
            lines{end+1} = sprintf('- %s %s #%d: no %s', rows(i).subject_fullname, ...
                rows(i).session_date, rows(i).session_number, rows(i).missing_table); %#ok<AGROW>
        end
        if numel(rows) > MAX_EXAMPLES
            lines{end+1} = sprintf('_... and %d more_', numel(rows) - MAX_EXAMPLES); %#ok<AGROW>
        end
        sections{end+1} = struct( ...
            'title', sprintf('%s: %d session(s), %s to %s', names{order(r)}, counts(r), ...
                dates{1}, dates{end}), ...
            'text', strjoin(lines, newline)); %#ok<AGROW>
    end
    if numel(names) > MAX_RIGS
        sections{end+1} = struct('title', '', 'text', ...
            sprintf('_... and %d more rigs_', numel(names) - MAX_RIGS));
    end
end


function id = session_id(row)
% The session only, so a session moving on to a later missing table (being
% ingested) isn't counted as new.
    id = sprintf('%s|%s|%d', row.subject_fullname, row.session_date, ...
        row.session_number);
end


function state = read_state(state_file)
% Empty when there is no usable state: a file this version didn't write (or
% edited by hand) only means the alert is sent again.
    state = [];
    try
        if exist(state_file, 'file')
            data = load(state_file, 'state');
            state = data.state;
            if ~(isstruct(state) && isscalar(state) && isfield(state, 'ids') && ...
                    iscellstr(state.ids) && isfield(state, 'sent_at') && ...
                    isa(state.sent_at, 'datetime') && isscalar(state.sent_at))
                error('report_sessions_missing_records:BadState', ...
                    'it does not hold the ids and time of the last alert');
            end
            % A state from before the check time was kept: checked when sent.
            if ~isfield(state, 'checked_at')
                state.checked_at = state.sent_at;
            end
            if ~(isa(state.checked_at, 'datetime') && isscalar(state.checked_at))
                error('report_sessions_missing_records:BadState', ...
                    'it does not hold the time of the last check');
            end
        end
    catch err
        state = [];
        warning('report_sessions_missing_records:StateUnreadable', ...
            'Could not read %s: %s', state_file, err.message);
    end
end


function write_state(state_file, ids, sent_at, checked_at)
% sent_at is NaT until a message was sent.
    state.ids = ids;
    state.sent_at = sent_at;
    state.checked_at = checked_at;
    try
        save(state_file, 'state');
    catch err
        warning('report_sessions_missing_records:StateNotSaved', ...
            'Could not save %s: %s', state_file, err.message);
    end
end
