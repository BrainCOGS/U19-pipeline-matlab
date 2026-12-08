function missing = find_sessions_missing_records(varargin)
% FIND_SESSIONS_MISSING_RECORDS Sessions that still lack pipeline records
% some days after they ran, e.g. because the behavior file never reached cup.
%
%   missing = find_sessions_missing_records(...)
%
%   A session that started on a rig and isn't flagged invalid_session is
%   expected to have, at least min_age_days after it ran:
%     acquisition.Session       (every task)
%     acquisition.SessionBlock  (unless is_bad_session = 1)
%     behavior.TowersSession    (unless is_bad_session = 1)
%     behavior.TowersBlock      (each good block, is_bad_block = 0)
%   Each session is listed once, for the first record it lacks. Sessions are
%   never flagged automatically: report_sessions_missing_records sends the
%   list to Slack, and someone fixes the copy or ingestion, or sets
%   invalid_session / is_bad_session by hand when the session really is bad,
%   which takes it out of the list.
%
%   There is no age limit by default: the pipeline retries these sessions
%   for ever, so they stay in the alert until they are ingested or flagged,
%   rather than being retried with nobody told.
%
%   Left out: unfinished sessions (is_finished = 0) with no acquisition.Session
%   and no behavior file on cup. These are runs aborted before ViRMEn saved a
%   file (most of the sessions once marked invalid), so there is nothing to
%   copy or ingest. An unfinished session whose file is on cup is listed: the
%   rig sets is_finished only after its own database insert succeeds, so a
%   saved session can be unfinished. A file still on the rig is the copy
%   job's to send, at any age, and it alerts when the copy fails. Only a
%   session that saved a file which then never reached cup and was lost from
%   the rig looks like an aborted run and isn't listed.
%
%   Name-value options:
%     'min_age_days'           days before a session is expected to be done (3)
%     'max_age_days'           oldest sessions checked, in days (Inf: all)
%     'today'                  for tests (default: today)
%     'include_test_subjects'  include testuser* subjects (false)
%     'check_files'            check whether the behavior file is on cup (true)
%
%   Returns a struct array with subject_fullname, session_date,
%   session_number, session_location, missing_table, file_on_cup (true,
%   false or NaN when the path can't be resolved) and is_finished.

    p = inputParser;
    addParameter(p, 'min_age_days', 3, @isnumeric);
    addParameter(p, 'max_age_days', Inf, @isnumeric);
    addParameter(p, 'today', datetime('today'), @(t) isa(t, 'datetime'));
    addParameter(p, 'include_test_subjects', false, @islogical);
    addParameter(p, 'check_files', true, @islogical);
    parse(p, varargin{:});
    opt = p.Results;

    window = sprintf('session_date <= "%s"', ...
        char(opt.today - days(opt.min_age_days), 'yyyy-MM-dd'));
    if isfinite(opt.max_age_days)
        window = sprintf('%s AND session_date >= "%s"', window, ...
            char(opt.today - days(opt.max_age_days), 'yyyy-MM-dd'));
    end
    if ~opt.include_test_subjects
        window = [window ' AND subject_fullname NOT LIKE "testuser%"'];
    end

    % Every check is restricted to these, so flagging a session
    % invalid_session (or is_bad_session below) takes it out of the alert.
    started = acquisition.SessionStarted & window & 'invalid_session = 0';
    towers = acquisition.Session & proj(started) & 'is_bad_session = 0' & ...
        struct('task', 'Towers');
    % Good blocks of sessions with a TowersSession, compared block by block so
    % a session with only some blocks in TowersBlock is listed too.
    good_blocks = acquisition.SessionBlock & 'is_bad_block = 0' & proj(towers) & ...
        proj(behavior.TowersSession);
    % The right-hand side is proj()'d because the tables share non-key
    % attributes (session_location). proj() of the restricted left-hand side
    % makes DataJoint write invalid SQL, so the left is left as it is.
    checks = {
        'acquisition.Session',      started - proj(acquisition.Session)
        'acquisition.SessionBlock', towers - proj(acquisition.SessionBlock)
        'behavior.TowersSession',   towers - proj(behavior.TowersSession)
        'behavior.TowersBlock',     good_blocks - proj(behavior.TowersBlock)
    };

    missing = struct('subject_fullname', {}, 'session_date', {}, 'session_number', {}, ...
        'session_location', {}, 'missing_table', {}, 'file_on_cup', {}, 'is_finished', {});
    seen = {};
    for c = 1:size(checks, 1)
        % Restricted by the relation, not by a list of keys, which DataJoint
        % warns about when it is long.
        info = fetch(acquisition.SessionStarted & proj(checks{c, 2}), 'session_location', ...
            'new_remote_path_behavior_file', 'is_finished');
        for i = 1:numel(info)
            id = sprintf('%s|%s|%d', info(i).subject_fullname, info(i).session_date, ...
                info(i).session_number);
            if ismember(id, seen)
                continue
            end
            seen{end+1} = id; %#ok<AGROW>
            row.subject_fullname = info(i).subject_fullname;
            row.session_date = info(i).session_date;
            row.session_number = info(i).session_number;
            row.session_location = info(i).session_location;
            row.missing_table = checks{c, 1};
            row.file_on_cup = NaN;
            if opt.check_files
                row.file_on_cup = file_on_cup(info(i).new_remote_path_behavior_file);
            end
            row.is_finished = info(i).is_finished;
            if is_aborted_run(row)
                continue
            end
            missing(end+1) = row; %#ok<AGROW>
        end
    end
end


function aborted = is_aborted_run(row)
% Unfinished, never ingested and no file on cup: nothing was saved to ingest.
    aborted = row.is_finished == 0 && strcmp(row.missing_table, 'acquisition.Session') ...
        && isequal(row.file_on_cup, false);
end


function on_cup = file_on_cup(remote_path)
    on_cup = NaN;
    try
        [~, path] = lab.utils.get_path_from_official_dir(remote_path);
        if ~isempty(path)
            on_cup = isfile(path);
        end
    catch
        % Unresolvable path: reported as unknown.
    end
end
