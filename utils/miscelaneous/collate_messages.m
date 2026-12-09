function msg = collate_messages(lines, max_lines, max_chars, label)
% COLLATE_MESSAGES Join many failure messages into one alert's text.
%
%   msg = collate_messages(lines, max_lines, max_chars, label)
%
%   lines      cell array of one-line failure messages
%   max_lines  how many to list (default 10); the rest are counted
%   max_chars  longest the text may be (default 2000), so the alert fits in
%              one Slack block (3000 characters, more is rejected) with room
%              for the alert's own words. Each line is cut to a fifth of it,
%              and lines that don't fit are counted with the rest.
%   label      what the lines are, in the header (default 'failure(s)')
%
%   Returns '' for no lines, otherwise "N <label>:" and one line each, so a
%   job that fails many times sends one message that names every failure
%   instead of only the last one.
%
% Example:
%   collate_messages({'a.mat: Access is denied', 'b.mat: No space left'})

    if nargin < 2 || isempty(max_lines)
        max_lines = 10;
    end
    if nargin < 3 || isempty(max_chars)
        max_chars = 2000;
    end
    if nargin < 4 || isempty(label)
        label = 'failure(s)';
    end
    if isempty(lines)
        msg = '';
        return
    end

    n = numel(lines);
    max_line_chars = floor(max_chars / 5);
    % Room kept for the header and the "... and N more" line.
    budget = max_chars - 60;
    msg = '';
    shown = 0;
    for i = 1:min(n, max_lines)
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
