function msg = collate_messages(lines, label)
% COLLATE_MESSAGES Join many failure messages into one alert's text.
%
%   msg = collate_messages(lines)
%   msg = collate_messages(lines, label)
%
%   lines  cell array of one-line failure messages
%   label  what the lines are, in the header (default 'failure(s)')
%
%   Returns '' for no lines, otherwise "N <label>:" and the first 10, one
%   per line, with the rest counted, so a job that fails many times sends one
%   message that names its failures instead of only the last one. The text
%   stays under 2000 characters (each line cut to 400, and lines that don't
%   fit counted with the rest), so the alert fits in one Slack block (3000
%   characters, more is rejected) with room for the alert's own words.
%
% Example:
%   collate_messages({'a.mat: Access is denied', 'b.mat: No space left'})

    MAX_LINES = 10;
    MAX_CHARS = 2000;
    if nargin < 2
        label = 'failure(s)';
    end
    if isempty(lines)
        msg = '';
        return
    end

    n = numel(lines);
    max_line_chars = floor(MAX_CHARS / 5);
    % Room kept for the header and the "... and N more" line.
    budget = MAX_CHARS - 60;
    msg = '';
    shown = 0;
    for i = 1:min(n, MAX_LINES)
        line = ['- ' strtrim(lines{i})];
        if numel(line) > max_line_chars
            line = [line(1:max_line_chars - 3) '...'];
        end
        if numel(msg) + numel(line) + 1 > budget
            break
        end
        msg = [msg newline line]; %#ok<AGROW>
        shown = shown + 1;
    end
    msg = sprintf('%d %s:%s', n, label, msg);
    if n > shown
        msg = sprintf('%s\n... and %d more', msg, n - shown);
    end
end
