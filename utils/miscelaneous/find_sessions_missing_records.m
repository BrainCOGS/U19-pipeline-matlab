function missing = find_sessions_missing_records(varargin)
% FIND_SESSIONS_MISSING_RECORDS Sessions that still lack pipeline records
% some days after they ran, e.g. because the behavior file never reached cup.
%
%   missing = find_sessions_missing_records(...)
%
%   A session that started on a rig and isn't flagged invalid_session is
%   expected to have, at least min_age_days after it ran:
%     acquisition.Session       (every task)
%     acquisition.SessionBlock  (Towers sessions, unless is_bad_session = 1)
%     behavior.TowersSession    (Towers sessions, unless is_bad_session = 1)
%     behavior.TowersBlock      (each good block, is_bad_block = 0)
%   The task is SessionStarted's. Each session is listed once, for the first
%   record it lacks. report_sessions_missing_records sends the list to
%   Slack, and someone fixes the copy or ingestion, or sets invalid_session /
%   is_bad_session by hand when the session really is bad, which takes it
%   out of the list.
%
%   There is no age limit by default: the pipeline retries these sessions
%   for ever, so they stay in the alert until they are ingested or flagged,
%   rather than being retried with nobody told.
%
%   Runs aborted before ViRMEn saved a file are flagged invalid_session by
%   the rig's copy job, the only place that can see there is no file on the
%   rig nor on cup. One still here after min_age_days (the copy job isn't
%   running, or couldn't reach cup) is listed, under 'behavior file not on
%   cup', so someone flags it.
%
%   Name-value options:
%     'min_age_days'           days before a session is expected to be done (3)
%     'max_age_days'           oldest sessions checked, in days (Inf: all)
%     'today'                  for tests (default: today)
%     'include_test_subjects'  include testuser* subjects (false)
%     'check_files'            check whether the behavior file is on cup (true)
%     'file_check_seconds'     time spent checking cup at most (120), newest
%                              sessions first; the rest are reported as
%                              unknown, so a slow or unreachable cup can't
%                              hold up populate_tables
%
%   Returns a struct array with subject_fullname, session_date,
%   session_number, session_location, missing_table, file_on_cup (true,
%   false or NaN when unknown) and is_finished.

    p = inputParser;
    addParameter(p, 'min_age_days', 3, @isnumeric);
    addParameter(p, 'max_age_days', Inf, @isnumeric);
    addParameter(p, 'today', datetime('today'), @(t) isa(t, 'datetime'));
    addParameter(p, 'include_test_subjects', false, @islogical);
    addParameter(p, 'check_files', true, @islogical);
    addParameter(p, 'file_check_seconds', 120, @isnumeric);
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
    % Towers sessions by the task they were started as, so a session of
    % another task isn't expected to have Towers records.
    towers = acquisition.Session & proj(started & struct('task', 'Towers')) & ...
        'is_bad_session = 0';
    % Good blocks of sessions with a TowersSession, compared block by block so
    % a session with only some blocks in TowersBlock is listed too.
    good_blocks = acquisition.SessionBlock & 'is_bad_block = 0' & proj(towers) & ...
        proj(behavior.TowersSession);
    % The right-hand side of each - is proj()'d because the tables share
    % non-key attributes (session_location). Only the left operand of - must
    % not be proj()'d (DataJoint then writes invalid SQL); proj() of a
    % restricted relation used to restrict another, as here and in the fetch
    % below, is fine. All of it runs against the production database.
    checks = {
        'acquisition.Session',      started - proj(acquisition.Session)
        'acquisition.SessionBlock', towers - proj(acquisition.SessionBlock)
        'behavior.TowersSession',   towers - proj(behavior.TowersSession)
        'behavior.TowersBlock',     good_blocks - proj(behavior.TowersBlock)
    };

    missing = struct('subject_fullname', {}, 'session_date', {}, 'session_number', {}, ...
        'session_location', {}, 'missing_table', {}, 'file_on_cup', {}, 'is_finished', {});
    seen = {};
    remote_paths = {};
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
            row.is_finished = info(i).is_finished;
            missing(end+1) = row; %#ok<AGROW>
            remote_paths{end+1} = info(i).new_remote_path_behavior_file; %#ok<AGROW>
        end
    end

    % Newest sessions first, so when the time runs out the ones left unknown
    % are the oldest, which earlier alerts already listed.
    if opt.check_files
        [~, newest_first] = sort({missing.session_date});
        file_check_spent = 0;
        for i = fliplr(newest_first(:)')
            if file_check_spent >= opt.file_check_seconds
                break
            end
            started_check = tic;
            missing(i).file_on_cup = file_on_cup(remote_paths{i});
            file_check_spent = file_check_spent + toc(started_check);
        end
    end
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
