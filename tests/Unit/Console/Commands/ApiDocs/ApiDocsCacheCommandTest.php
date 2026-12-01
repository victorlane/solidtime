<?php

declare(strict_types=1);

namespace Tests\Unit\Console\Commands\ApiDocs;

use App\Console\Commands\ApiDocs\ApiDocsCacheCommand;
use App\Extensions\Scramble\CachedDocumentResult;
use App\Extensions\Scramble\JsonCachedGenerator;
use Dedoc\Scramble\CacheableGenerator;
use Dedoc\Scramble\Generator;
use Dedoc\Scramble\Infer\Context;
use Dedoc\Scramble\Scramble;
use Illuminate\Console\Command;
use Illuminate\Support\Facades\Cache;
use PHPUnit\Framework\Attributes\CoversClass;
use Tests\TestCaseWithDatabase;

#[CoversClass(ApiDocsCacheCommand::class)]
#[CoversClass(JsonCachedGenerator::class)]
#[CoversClass(CachedDocumentResult::class)]
class ApiDocsCacheCommandTest extends TestCaseWithDatabase
{
    protected function setUp(): void
    {
        parent::setUp();
        // Scramble keeps its inference context in a static property, which would otherwise outlive the refreshed application
        Context::reset();
        config(['scramble.cache.store' => 'array']);
    }

    public function test_command_caches_the_openapi_document(): void
    {
        // Act
        $exitCode = $this->withoutMockingConsoleOutput()->artisan('api-docs:cache');

        // Assert
        $this->assertSame(Command::SUCCESS, $exitCode);
        $this->assertTrue(Cache::store('array')->has('scramble.openapi:default'));
    }

    public function test_command_succeeds_even_if_the_document_can_not_be_cached(): void
    {
        // Arrange
        config(['scramble.cache.store' => 'store-that-does-not-exist']);

        // Act
        $exitCode = $this->withoutMockingConsoleOutput()->artisan('api-docs:cache');

        // Assert
        $this->assertSame(Command::SUCCESS, $exitCode);
    }

    public function test_command_is_part_of_optimize(): void
    {
        // Act
        $exitCode = $this->withoutMockingConsoleOutput()->artisan('optimize', ['--except' => 'config,events,routes,views']);

        // Assert
        $this->assertSame(Command::SUCCESS, $exitCode);
        $this->assertTrue(Cache::store('array')->has('scramble.openapi:default'));
    }

    public function test_documentation_routes_resolve_the_json_cached_generator(): void
    {
        // Act
        $generator = app(CacheableGenerator::class);

        // Assert
        $this->assertInstanceOf(JsonCachedGenerator::class, $generator);
    }

    public function test_cached_document_is_served_from_a_file_cache_that_refuses_to_unserialize_objects(): void
    {
        // Arrange: the production setup, a file store with object unserialization disabled
        config(['scramble.cache.store' => 'file', 'cache.serializable_classes' => false]);
        Cache::store('file')->forget('scramble.openapi:default');
        $this->withoutMockingConsoleOutput()->artisan('api-docs:cache');
        $expected = json_decode((string) Cache::store('file')->get('scramble.openapi:default'), true);
        // From here on, generating the document again would fail the test
        $this->mock(Generator::class)->shouldNotReceive('generate');

        // Act
        $result = app(CacheableGenerator::class)->generate(Scramble::getGeneratorConfig(Scramble::DEFAULT_API));

        // Assert
        $this->assertInstanceOf(CachedDocumentResult::class, $result);
        $this->assertIsArray($expected);
        $this->assertSame($expected, $result->spec());
        $this->assertArrayHasKey('paths', $result->spec());

        // Cleanup
        Cache::store('file')->forget('scramble.openapi:default');
    }
}
