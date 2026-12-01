<?php

declare(strict_types=1);

namespace App\Providers;

use App\Auth\ActiveUserProvider;
use App\Models\Passport\AuthCode;
use App\Models\Passport\Client;
use App\Models\Passport\RefreshToken;
use App\Models\Passport\Token;
use App\Models\User;
use DateInterval;
use Illuminate\Auth\AuthenticationException;
use Illuminate\Contracts\Foundation\Application;
use Illuminate\Foundation\Support\Providers\AuthServiceProvider as ServiceProvider;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Gate;
use Laravel\Passport\Passport;

class AuthServiceProvider extends ServiceProvider
{
    /**
     * The model to policy mappings for the application.
     *
     * @var array<class-string, class-string>
     */
    protected $policies = [
    ];

    public function register(): void
    {
        parent::register();

        // The device authorization grant is not used and has no views. Passport registers its routes
        // while booting, so the grant has to be disabled before that, during registration.
        Passport::$deviceCodeGrantEnabled = false;
    }

    /**
     * Register any authentication / authorization services.
     */
    public function boot(): void
    {
        // Replaces the built-in eloquent user provider, so that no authentication flow can
        // resolve a placeholder user. The driver name is kept, because Passport recognizes
        // only providers that are configured with the driver "eloquent".
        Auth::provider('eloquent', function (Application $app, array $config): ActiveUserProvider {
            return new ActiveUserProvider($app->make('hash'), $config['model']);
        });

        // Gate used by Scramble's RestrictedDocsAccess middleware to guard `/docs/api` and
        // `/docs/api.json`. The generated OpenAPI document only describes the public API surface,
        // which every role (owner, manager, employee) is allowed to use with a personal access
        // token, so every member of an organization may read it. The `User` type hint makes the
        // gate deny guests automatically, and the docs routes additionally require a session.
        Gate::define('viewApiDocs', function (User $user): bool {
            return $user->organizations()->exists();
        });

        // Passport's authorization endpoint prompts guests to log in by throwing an
        // AuthenticationException without a redirect target. Since Laravel 13 such an
        // exception renders as an empty 401 instead of falling back to the login route.
        AuthenticationException::redirectUsing(fn (): string => route('login'));

        // define scopes for passport tokens
        Passport::tokensCan([
            'create' => 'Create resources',
            'read' => 'Read Resources',
            'update' => 'Update Resources',
            'delete' => 'Delete Resources',
        ]);

        // default scope for passport tokens
        Passport::setDefaultScope([
            // 'create',
            'read',
            // 'update',
            // 'delete',
        ]);

        Passport::useTokenModel(Token::class);
        Passport::useRefreshTokenModel(RefreshToken::class);
        Passport::useAuthCodeModel(AuthCode::class);
        Passport::useClientModel(Client::class);

        Passport::authorizationView('auth.oauth.authorize');

        // Passport::tokensExpireIn(now()->addDays(15));
        // Passport::refreshTokensExpireIn(now()->addDays(30));
        // A fixed interval: a date would be turned into an interval against a later clock reading,
        // which makes the lifetime a few microseconds short of a year.
        Passport::personalAccessTokensExpireIn(new DateInterval('P1Y'));
    }
}
