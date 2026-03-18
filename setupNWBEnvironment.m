function setupNWBEnvironment()
% setupNWBEnvironment - One-time setup for MatNWB with fiber photometry extensions.
%
% Run this once before using exportProcessedToNWB. It:
%   1. Verifies MatNWB is on the Matlab path
%   2. Generates core NWB type classes (generateCore)
%   3. Installs ndx-ophys-devices and ndx-fiber-photometry extensions
%   4. Verifies the generated type classes exist
%
% Prerequisites:
%   - MatNWB must be downloaded and on the Matlab path
%     (get it from https://github.com/NeurodataWithoutBorders/matnwb)
%   - Internet connection for extension installation
%
% Usage:
%   >> addpath(genpath('/path/to/matnwb'))
%   >> setupNWBEnvironment()

%% Check MatNWB is available
if ~exist('generateCore', 'file')
    error(['MatNWB not found on path. Download from:\n' ...
        '  https://github.com/NeurodataWithoutBorders/matnwb\n' ...
        'Then run: addpath(genpath(''/path/to/matnwb''))']);
end

%% Generate core NWB types
fprintf('Generating core NWB types...\n');
generateCore();
fprintf('  Done.\n');

%% Install extensions
fprintf('Installing ndx-ophys-devices extension...\n');
nwbInstallExtension('ndx-ophys-devices');
fprintf('  Done.\n');

fprintf('Installing ndx-fiber-photometry extension...\n');
nwbInstallExtension('ndx-fiber-photometry');
fprintf('  Done.\n');

%% Verify key types exist
typesToCheck = {
    'types.core.NwbFile'
    'types.core.Subject'
    'types.core.TimeSeries'
    'types.core.ProcessingModule'
    'types.core.BehavioralTimeSeries'
    'types.core.TimeIntervals'
};

fprintf('\nVerifying core types:\n');
allGood = true;
for i = 1:length(typesToCheck)
    if exist(typesToCheck{i}, 'class')
        fprintf('  [OK] %s\n', typesToCheck{i});
    else
        fprintf('  [MISSING] %s\n', typesToCheck{i});
        allGood = false;
    end
end

% Check extension types (these may vary depending on extension version)
extTypes = {
    'types.ndx_fiber_photometry.FiberPhotometryResponseSeries'
    'types.ndx_fiber_photometry.FiberPhotometry'
    'types.ndx_fiber_photometry.FiberPhotometryTable'
};

fprintf('\nVerifying fiber photometry extension types:\n');
for i = 1:length(extTypes)
    if exist(extTypes{i}, 'class')
        fprintf('  [OK] %s\n', extTypes{i});
    else
        fprintf('  [MISSING] %s  (may use fallback TimeSeries)\n', extTypes{i});
        allGood = false;
    end
end

if allGood
    fprintf('\nSetup complete. All types available.\n');
else
    fprintf(['\nSetup complete with warnings. Missing extension types\n' ...
        'will cause exportProcessedToNWB to fall back to plain TimeSeries.\n' ...
        'This still produces valid NWB files.\n']);
end

end
