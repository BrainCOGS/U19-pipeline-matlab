function populate_schedule_for_tomorrow()

    % This is the nightly update command for the scheduler

    % Everything worth telling is collected here and sent at the end as one
    % message per channel (report_schedule_population), not one per event.
    % It is also sent when a later step throws, so it isn't lost.
    notes = {};
    failure_summary = {};
    failures = {};

    try
        today = datetime('now','Format','yyyy-MM-dd');
        today_str = char(today);
        query = struct;
        query.date = today_str;

        one_date = fetch(scheduler.Schedule & 'subject_fullname is not NULL' & query,'*');
        tomorrow = char(today + caldays(1));

        % If today's schedule is empty, look back up to 5 days for a non-empty source
        found = ~isempty(one_date);
        if ~found
            for k = 1:5
                candidate_date = today - caldays(k);
                candidate_str = char(candidate_date);
                try
                    candidate_entries = fetch(scheduler.Schedule & sprintf('date="%s" AND subject_fullname IS NOT NULL', candidate_str), '*');
                    n_entries = numel(candidate_entries);
                catch
                    n_entries = 0;
                end

                if n_entries > 0
                    notes{end+1} = sprintf('Today (%s) was empty — re-populated from %s (%d entries).', today_str, candidate_str, n_entries); %#ok<AGROW>

                    % First try to populate today from candidate
                    [candidate_entries(:).date] = deal(today_str);
                    [fcount, today_failures] = attempt_insert_schedule(candidate_entries);

                    if fcount == 0
                        % If successful, fetch today's entries to use as source for tomorrow
                        one_date = fetch(scheduler.Schedule & sprintf('date="%s" AND subject_fullname IS NOT NULL', today_str), '*');
                    else
                        notes{end+1} = sprintf('Failed to populate today (%s) from %s: %d failures', today_str, candidate_str, fcount); %#ok<AGROW>
                        failure_summary{end+1} = sprintf('Today (%s), copied from %s: *%d out of %d* failed', today_str, candidate_str, fcount, n_entries); %#ok<AGROW>
                        failures = [failures today_failures]; %#ok<AGROW>
                        % Use candidate entries directly for tomorrow
                        [candidate_entries(:).date] = deal(tomorrow);
                        one_date = candidate_entries;
                    end

                    found = true;
                    break;
                end
            end
        end

        if ~found
            notes{end+1} = sprintf('No schedule entries found for today (%s) nor in previous five days — nothing to insert for %s.', today_str, tomorrow);
        else
            % Prepare entries for tomorrow
            [one_date(:).date] = deal(tomorrow);
            [one_date(:).level] = deal(0);
            [one_date(:).sublevel] = deal(0);

            % populate_tables runs every hour: entries already there for
            % tomorrow (same date, location, timeslot) aren't inserted again,
            % or every run after the first would fail on all of them.
            n_tomorrow = length(one_date);
            one_date = not_yet_scheduled(one_date);

            % Insert using helper which will perform bulk then individual inserts
            [failed_count, failed_entries] = attempt_insert_schedule(one_date);

            if isempty(one_date)
                fprintf('Tomorrow (%s) is already scheduled (%d entries).\n', tomorrow, n_tomorrow);
            elseif failed_count > 0
                failure_summary{end+1} = sprintf('Tomorrow (%s): *%d out of %d* failed', tomorrow, failed_count, length(one_date));
                failures = [failures failed_entries];
            else
                fprintf('All entries inserted successfully.\n');
            end
        end
    catch err
        % What happened before the error is still sent; populate_tables
        % reports the error itself.
        % A failure to report must not replace the error being rethrown.
        try
            report_schedule_population(schedule_report(notes, failure_summary, failures));
        catch report_err
            warning('populate_schedule_for_tomorrow:ReportFailed', ...
                'Could not report what was collected before the error: %s', report_err.message);
        end
        rethrow(err);
    end

    % One message to rig_scheduling (notes) and one to dev_notifications
    % (every insert failure, today's and tomorrow's).
    report_schedule_population(schedule_report(notes, failure_summary, failures));

end


function report = schedule_report(notes, failure_summary, failures)
    report = struct();
    report.notes = notes;
    report.failure_summary = failure_summary;
    report.failures = failures;
end


function entries = not_yet_scheduled(entries)
    % The entries whose (date, location, timeslot) isn't in scheduler.Schedule yet.
    if isempty(entries)
        return;
    end
    existing = fetch(scheduler.Schedule & struct('date', char(entries(1).date)));
    if isempty(existing)
        return;
    end
    key_of = @(e) sprintf('%s|%s|%d', char(e.date), e.location, e.timeslot);
    taken = arrayfun(key_of, existing, 'UniformOutput', false);
    entries = entries(~ismember(arrayfun(key_of, entries, 'UniformOutput', false), taken));
end

function [failed_count, failed_entries] = attempt_insert_schedule(entries)
    % Attempt a bulk insert into scheduler.Schedule; on failure try per-entry inserts.
    failed_count = 0;
    failed_entries = {};
    if isempty(entries)
        return;
    end

    conn = dj.conn();
    try
        conn.startTransaction;
        insert(scheduler.Schedule, entries);
        conn.commitTransaction;
        return;
    catch
        try
            conn.cancelTransaction;
        catch
        end
    end

    % Bulk failed — try individual inserts
    try
        conn.startTransaction;
        N = length(entries);
        failures = cell(1, N);
        fc = 0;
        for ii = 1:N
            try
                insert(scheduler.Schedule, entries(ii));
            catch insert_error
                fc = fc + 1;
                fi.index = ii;
                if isfield(entries(ii), 'subject_fullname')
                    fi.subject_fullname = entries(ii).subject_fullname;
                else
                    fi.subject_fullname = '';
                end
                if isfield(entries(ii), 'date')
                    fi.date = entries(ii).date;
                else
                    fi.date = '';
                end
                fi.error_message = insert_error.message;
                failures{fc} = fi;
            end
        end
        conn.commitTransaction;
        failed_count = fc;
        failed_entries = failures(1:fc);
    catch e2
        try
            conn.cancelTransaction;
        catch
        end
        warning('attempt_insert_schedule:TransactionError', 'Failed during individual inserts: %s', e2.message);
        failed_count = length(entries);
        failed_entries = cell(1, failed_count);
        for ii = 1:failed_count
            fi.index = ii; fi.subject_fullname = ''; fi.date = entries(min(ii,end)).date; fi.error_message = 'Transaction failure';
            failed_entries{ii} = fi;
        end
    end
end
