function sent = report_populate_errors(results, varargin)
% REPORT_POPULATE_ERRORS Send populate_tables' failures to Slack.
%
%   sent = report_populate_errors(results, ...)
%
%   results comes from populate_and_collect_errors / add_populate_failure.
%   The message lists, per step, how many keys failed and the most common
%   errors, each with an example key. The summary is also printed for the
%   cron log.
%
%   populate_tables runs every hour and retries failed keys each run, so the
%   same failures are reported at most once every 'repeat_hours'. A failure is
%   new when its step, key (if any) and kind of error (the root cause's
%   identifier, or its message without numbers) weren't in the last message:
%   it is reported on the next run, even when its step was already failing
%   for other keys, or the key was failing for another reason. Fewer failures send nothing, and one
%   message says when all failures have cleared.
%
%   Name-value options:
%     'webhook_name'   lab.SlackWebhooks entry (default 'dev_notifications')
%     'state_file'     remembers the last report between runs
%                      (default <tempdir>/u19_populate_errors_last_report.mat)
%     'repeat_hours'   hours before the same failing steps are sent again (24)
%     'mention_users'  Slack ids to mention (default: the devs group)
%     'slack_fn'       stand-in for send_slack_notification_rich, for tests
%     'now'            the current time, for tests
%
%   Returns true when a message was sent. Never throws: when Slack doesn't
%   accept the message it is a warning, nothing is remembered, and the report
%   is sent again on the next run.

    p = inputParser;
    addParameter(p, 'webhook_name', 'dev_notifications', @ischar);
    addParameter(p, 'state_file', ...
        fullfile(tempdir, 'u19_populate_errors_last_report.mat'), @ischar);
    addParameter(p, 'repeat_hours', 24, @isnumeric);
    addParameter(p, 'mention_users', [], @(x) isempty(x) || iscell(x));
    addParameter(p, 'slack_fn', @send_slack_notification_rich, ...
        @(f) isa(f, 'function_handle'));
    addParameter(p, 'now', datetime('now'), @(t) isa(t, 'datetime'));
    parse(p, varargin{:});
    opt = p.Results;

    sent = false;
    steps = sort({results.step});
    ids = failure_ids(results);
    last = read_state(opt.state_file);

    if isempty(results)
        fprintf('populate_tables: no populate errors\n');
        if ~isempty(last) && ~isempty(last.steps)
            text = sprintf('All tables populated without errors. Failing before: %s.', ...
                strjoin(last.steps, ', '));
            sent = send(opt, {}, 'title', 'populate_tables errors cleared', ...
                'text', text, 'emoji', ':white_check_mark:');
        end
        if sent
            write_state(opt.state_file, {}, {}, opt.now);
        end
        return
    end

    n_failed = sum(arrayfun(@(r) numel(r.errors), results));
    text = sprintf(['%d failure(s) in %d step(s) of populate_tables on %s. ' ...
        'Failed keys are retried every run; the same failures are ' ...
        'reported again after %g hours.'], ...
        n_failed, numel(results), host_name(), opt.repeat_hours);
    sections = arrayfun(@step_section, results, 'UniformOutput', false);
    fprintf('%s\n', text);
    for i = 1:numel(sections)
        fprintf('%s\n%s\n', sections{i}.title, sections{i}.text);
    end

    % A step that keeps failing for the same keys doesn't hide a new failure
    % of that step: only failures all in the last report are held back.
    if ~isempty(last) && all(ismember(ids, last.ids)) && ...
            hours(opt.now - last.sent_at) < opt.repeat_hours
        fprintf('No failure beyond the report sent at %s; not sent again.\n', ...
            char(last.sent_at));
        return
    end

    mention_users = opt.mention_users;
    if isempty(mention_users)
        mention_users = devs_group();
    end
    sent = send(opt, mention_users, 'title', 'populate_tables errors', ...
        'text', text, 'sections', sections, 'emoji', ':x:');
    if sent
        write_state(opt.state_file, steps, ids, opt.now);
    end
end


function ok = send(opt, mention_users, varargin)
% True only when Slack accepted the message: send_slack_notification_rich
% warns instead of throwing, so its result is what says it was delivered.
    try
        ok = isequal(opt.slack_fn(opt.webhook_name, varargin{:}, 'mention_users', mention_users), true);
        reason = 'Slack did not accept it (see the warning above)';
    catch err
        ok = false;
        reason = err.message;
    end
    if ~ok
        warning('report_populate_errors:SlackFailed', ...
            'Could not send the populate errors to Slack: %s', reason);
    end
end


function ids = failure_ids(results)
% One id per failure: its step, its key (if the step has keys) and what kind
% of error it is, so a key that starts failing for another reason is new.
    ids = {};
    for r = 1:numel(results)
        for k = 1:numel(results(r).errors)
            what = error_kind(results(r).errors(k));
            if numel(results(r).keys) >= k
                what = sprintf('%s|%s', key_text(results(r).keys(k)), what);
            end
            ids{end+1} = sprintf('%s|%s', results(r).step, what); %#ok<AGROW>
        end
    end
end


function kind = error_kind(err)
% The root cause's identifier, or without one its message with the numbers
% taken out: a message can name a date or a count that changes from run to
% run, and that would make the same failure look new every hour.
    while ~isempty(err.cause)
        err = err.cause{1};
    end
    kind = err.identifier;
    if isempty(kind)
        kind = regexprep(err.message, '\d+', '#');
    end
end


function section = step_section(result)
% "<step>: N failed" with the most common errors and an example key each.
    MAX_GROUPS = 3;
    MAX_MESSAGE = 400;
    errors = result.errors;
    n = numel(errors);
    roots = arrayfun(@root_message, errors, 'UniformOutput', false);
    [groups, first, idx] = unique(roots, 'stable');
    counts = accumarray(idx(:), 1);
    [counts, order] = sort(counts, 'descend');

    lines = {};
    for g = 1:min(MAX_GROUPS, numel(groups))
        k = first(order(g));
        line = sprintf('- %dx %s', counts(g), ...
            slack_escape(truncate(errors(k).message, MAX_MESSAGE)));
        if numel(result.keys) >= k
            line = sprintf('%s\n      _e.g._ %s', line, slack_escape(key_text(result.keys(k))));
        end
        lines{end+1} = line; %#ok<AGROW>
    end
    if numel(groups) > MAX_GROUPS
        lines{end+1} = sprintf('_... and %d other errors_', numel(groups) - MAX_GROUPS);
    end
    section.title = sprintf('%s: %d failed', result.step, n);
    section.text = truncate(strjoin(lines, newline), 2900);
end


function msg = root_message(err)
% Errors with the same root cause are grouped even if their keys differ.
    while ~isempty(err.cause)
        err = err.cause{1};
    end
    msg = err.message;
end


function txt = key_text(key)
    fields = fieldnames(key);
    parts = cell(1, numel(fields));
    for i = 1:numel(fields)
        value = key.(fields{i});
        if isnumeric(value) || islogical(value)
            value = num2str(value);
        end
        parts{i} = sprintf('%s=%s', fields{i}, char(string(value)));
    end
    txt = strjoin(parts, ', ');
end


function s = truncate(s, n)
    if numel(s) > n
        s = [s(1:n-3) '...'];
    end
end


function s = slack_escape(s)
    s = strrep(s, '&', '&amp;');
    s = strrep(s, '<', '&lt;');
    s = strrep(s, '>', '&gt;');
end


function name = host_name()
    [status, name] = system('hostname');
    name = strtrim(name);
    if status ~= 0 || isempty(name)
        name = 'unknown host';
    end
end


function ids = devs_group()
    ids = {};
    try
        ids = {fetch1(lab.SlackGroups & 'group_name="devs"', 'group_id')};
    catch
        % Send without the mention.
    end
end


function state = read_state(state_file)
% Empty when there is no usable state: that only means the report is sent
% again. A state from before failures were kept by key has no ids; it still
% says which steps were failing, for the "cleared" message.
    state = [];
    try
        if exist(state_file, 'file')
            data = load(state_file, 'state');
            state = data.state;
            if isstruct(state) && isscalar(state) && ~isfield(state, 'ids')
                state.ids = {};
            end
            if ~(isstruct(state) && isscalar(state) && isfield(state, 'steps') && ...
                    isfield(state, 'ids') && iscellstr(state.ids) && ...
                    isfield(state, 'sent_at') && isa(state.sent_at, 'datetime'))
                state = [];
            end
        end
    catch err
        state = [];
        warning('report_populate_errors:StateUnreadable', ...
            'Could not read %s: %s', state_file, err.message);
    end
end


function write_state(state_file, steps, ids, sent_at)
    state.steps = steps;
    state.ids = ids;
    state.sent_at = sent_at;
    try
        save(state_file, 'state');
    catch err
        warning('report_populate_errors:StateNotSaved', ...
            'Could not save %s: %s', state_file, err.message);
    end
end
