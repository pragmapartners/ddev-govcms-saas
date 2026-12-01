Feature: Homepage
  @api
  Scenario: The fixture theme renders the homepage
    Given I am an anonymous user
    When I go to the homepage
    Then I should see "Rendered by the ddevtest theme"
