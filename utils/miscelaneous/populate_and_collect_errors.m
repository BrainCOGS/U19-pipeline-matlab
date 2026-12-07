function results = populate_and_collect_errors(results, table_name)
% POPULATE_AND_COLLECT_ERRORS Populate a table and add its failures to results.
%
%   results = populate_and_collect_errors(results, 'behavior.TowersBlock')
%
%   Keys that fail are skipped and added to results (see add_populate_failure)
%   so the remaining keys and tables still populate. An error outside a key,
%   e.g. the table class failing to load, is added as the step's error.
%   report_populate_errors sends the results to Slack.

    try
        [failed_keys, errors] = populate(feval(table_name));
    catch err
        failed_keys = struct([]);
        errors = err;
    end
    results = add_populate_failure(results, table_name, failed_keys, errors);
end
