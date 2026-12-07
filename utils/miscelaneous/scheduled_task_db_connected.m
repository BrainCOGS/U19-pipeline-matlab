function connected = scheduled_task_db_connected(new_value)
% SCHEDULED_TASK_DB_CONNECTED Whether this nightly task connected to the
% database through connect_scheduled_task_db.
%
%   tf = scheduled_task_db_connected() returns the state (false until set).
%   scheduled_task_db_connected(tf) sets it; connect_scheduled_task_db does
%   this, and tests use it to pick a state.
%
% notify_scheduled_task_failure and record_scheduled_task_run check this
% instead of asking dj.conn, because calling dj.conn without a connection is
% exactly what logs in with dj_local_conf.json's credentials.

persistent state
if nargin
    state = logical(new_value);
end
if isempty(state)
    state = false;
end
connected = state;
end
